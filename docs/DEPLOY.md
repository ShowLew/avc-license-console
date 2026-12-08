# 部署

目标形态：**一台 Linux 服务器 + 一个 MySQL + nginx 终止 TLS**。下面的命令按
Ubuntu 22.04 / Debian 12 写，别的发行版换包管理器即可。

## 0. 先想清楚的三件事

1. **私钥不能进 git。** 它和插件里内置的公钥必须是一对；丢了私钥 = 所有已售出的
   授权都要换码，泄露了私钥 = 谁都能伪造授权。放 `/etc/avc/license-private.pem`，
   属主 `avc`，权限 `600`。
2. **授权码只存摘要。** 后台只能看到尾四位；买家丢了自己那串码，只能换码（换码
   会作废旧码），不能「查一下」。
3. **到期不是错误。** `/v1/verify` 对到期的码仍返回 200 + 一枚过期令牌，插件据此
   进入宽限期。真正的关停由插件的 `licenseGraceDays` 决定，不在这里。

## 1. 系统依赖

```bash
sudo apt install -y ruby-full build-essential libmysqlclient-dev nginx git
# Ruby 3.2+；发行版自带的太老就用 rbenv / mise：
#   curl -fsSL https://mise.run | sh && mise install ruby@3.2.1
```

## 2. 数据库

```sql
CREATE DATABASE avc_license_console_production CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci;
CREATE USER 'avc_license'@'127.0.0.1' IDENTIFIED BY '强口令';
GRANT ALL PRIVILEGES ON avc_license_console_production.* TO 'avc_license'@'127.0.0.1';
FLUSH PRIVILEGES;
```

MySQL 5.7 和 8.x 都可以。5.7 上注意 `sql_mode` 里不要有 `NO_ZERO_DATE` 之外的怪东西
（`config/database.yml` 已经把会话级 `sql_mode` 固定成一组安全值）。

## 3. 代码与环境变量

```bash
sudo useradd -m -s /bin/bash avc
sudo -u avc -H git clone <仓库地址> /home/avc/avc-license-console
```

`/etc/avc/env`（`chmod 600`，属主 `avc`）：

```bash
RAILS_ENV=production
DATABASE_HOST=127.0.0.1
DATABASE_USERNAME=avc_license
DATABASE_PASSWORD=强口令
DATABASE_NAME=avc_license_console_production

# 私钥：只给路径，不要把 PEM 文本写进 systemd unit（会出现在 ps 里）
AVC_LICENSE_PRIVATE_KEY_PATH=/etc/avc/license-private.pem

# 会话与 Host 白名单（防 Host 头注入）
SECRET_KEY_BASE=<bin/rails secret 的输出>
AVC_ALLOWED_HOSTS=license.example.com
FORCE_SSL=true
COOKIE_SECURE=true

# 首次部署用，建完管理员就可以删掉
AVC_ADMIN_EMAIL=you@example.com
AVC_ADMIN_PASSWORD=<强口令>
```

```bash
sudo -u avc -H bash -lc '
  cd /home/avc/avc-license-console &&
  bundle config set --local deployment true &&
  bundle config set --local without "development test" &&
  bundle install
'
```

> macOS 上编译 `mysql2` 需要 `--with-mysql-config`；Linux 装了 `libmysqlclient-dev`
> 就不用。

## 4. 建库、建种子、自检

```bash
sudo -u avc -H bash -lc '
  set -a; . /etc/avc/env; set +a
  cd /home/avc/avc-license-console
  bin/rails db:prepare
  bin/rails db:seed
  bin/rails assets:precompile
  bin/rails signer:check
'
```

`signer:check` 必须打印 ✅。它做的正是插件会做的事：用**插件内置的那把公钥**
验一枚本服务签出来的令牌。失败就说明私钥配错了，此时插件会一律报
「令牌验签失败」——先修这里，别去查插件。

## 5. systemd

`/etc/systemd/system/avc-license.service`：

```ini
[Unit]
Description=AVC License Console
After=network.target mysql.service

[Service]
Type=simple
User=avc
WorkingDirectory=/home/avc/avc-license-console
EnvironmentFile=/etc/avc/env
ExecStart=/home/avc/avc-license-console/bin/rails server -b 127.0.0.1 -p 3000
Restart=always
RestartSec=3
# 让 Rails 的 stdout 进 journald
StandardOutput=journal
StandardError=journal

[Install]
WantedBy=multi-user.target
```

```bash
sudo systemctl daemon-reload
sudo systemctl enable --now avc-license
sudo journalctl -u avc-license -f
```

## 6. nginx（TLS 终止 + 只放行 /v1）

插件只需要 `/v1/*`；后台页面建议**只开内网 / 加 basic auth / 只允许 VPN**。

```nginx
server {
  listen 443 ssl http2;
  server_name license.example.com;

  ssl_certificate     /etc/letsencrypt/live/license.example.com/fullchain.pem;
  ssl_certificate_key /etc/letsencrypt/live/license.example.com/privkey.pem;

  # 插件端点：公开
  location /v1/ {
    proxy_pass http://127.0.0.1:3000;
    proxy_set_header Host $host;
    proxy_set_header X-Real-IP $remote_addr;
    proxy_set_header X-Forwarded-For $proxy_add_x_forwarded_for;
    proxy_set_header X-Forwarded-Proto $scheme;
  }

  # 后台：只给内网
  location / {
    allow 10.0.0.0/8;
    allow 192.168.0.0/16;
    allow 127.0.0.1;
    deny all;

    proxy_pass http://127.0.0.1:3000;
    proxy_set_header Host $host;
    proxy_set_header X-Forwarded-Proto $scheme;
  }
}
```

配好之后把插件的 `licenseServerUrl` 设成 `https://license.example.com`
（不带 `/v1`，插件自己拼）。

## 7. 备份

需要备份的只有两样：

```bash
# 1) 数据库（账号、授权摘要、事件）
mysqldump -u avc_license -p --single-transaction avc_license_console_production | gzip > avc-$(date +%F).sql.gz

# 2) 私钥（丢了要重签所有令牌）
sudo tar czf avc-key-$(date +%F).tgz /etc/avc/license-private.pem /etc/avc/env
```

私钥备份要**离线**存。别和数据库备份放一起：拖库的人不需要私钥就能看数据，
需要私钥的人拿到私钥就能伪造授权。

## 8. 升级

```bash
sudo -u avc -H bash -lc '
  set -a; . /etc/avc/env; set +a
  cd /home/avc/avc-license-console
  git pull
  bundle install
  bin/rails db:migrate
  bin/rails assets:precompile
'
sudo systemctl restart avc-license
```

## 9. 密钥轮换（迫不得已才做）

换私钥意味着**所有已签出的令牌都会验不过**，插件的 6 小时复核会立刻把用户打回
未授权。所以流程是：

1. 新私钥放好，`signer:check` 指向新的公钥。
2. 发一个**同时内置新旧两把公钥**的插件版本（插件目前只内置一把，需要改代码）。
3. 等所有用户升级完，再撤掉旧公钥。

没做第 2 步就换，等于给所有用户来一次停机。
