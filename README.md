# avc-license-console · AI 视频画布授权服务器

给 DSH 插件 [`ai-video-canvas`](../ai-video-canvas) 用的**注册用户与授权管理后台**。
Rails 7.2 + MySQL。

插件本身不判断「能不能用」，它只做一件事：**验签**。所有判定（套餐、功能位、并发、
镜头上限、到期、撤销）都写在服务器签出去的令牌里，私钥只在服务器上。

```
                 ┌──────────────────────────────┐
  买家粘贴授权码  │  DSH 插件（ai-video-canvas）  │
  AVC-XXXX-…  →  │  POST /v1/verify { key }     │
                 └──────────────┬───────────────┘
                                │  TLS
                 ┌──────────────▼───────────────┐
                 │  avc-license-console (Rails)  │
                 │  MySQL：账号 / 授权 / 套餐     │
                 └──────────────┬───────────────┘
                                │ 私钥签 Ed25519
                                ▼
                  { token, exp, plan, features, maxConcurrent }
                  插件本地验签、本地判断到期与宽限期
```

## 为什么是这个形状

| 决定 | 理由 |
|---|---|
| 令牌自证，不靠「联网问一句能不能用」 | 断网不能变成绕过，服务器挂了也不能让所有人一起过期 |
| 私钥只在服务器，公钥内置在插件里 | 改了本机文件也改不出功能位 |
| 库里只存授权码的 `sha256` | 数据被拖走也拿不到能用的码 |
| 到期仍签令牌（`exp` 在过去） | 插件据此进宽限期，而不是把正在剪片的人当场锁死 |

契约和插件原有的 `scripts/license-server.mjs` **逐字节一致**，换掉那个 Node 脚本
不需要动插件一行代码。

## 快速开始（本地）

Ruby 3.2.1 / Rails 7.2.4 / MySQL 5.7.20 已验证可用。依赖装在项目内 `vendor/bundle`，
不污染全局 gem。

```bash
# 1. 依赖（macOS + Homebrew mysql-client@5.7 时才需要那行 build 配置；
#    装了 libmysqlclient-dev 的 Linux 上直接 bundle install 即可）
bundle config build.mysql2 --with-mysql-config="$(brew --prefix mysql-client@5.7)/bin/mysql_config"
bundle install

# 2. 数据库
mysql -uroot -p -e "CREATE DATABASE avc_license_console_development CHARACTER SET utf8mb4"
export DATABASE_USERNAME=root DATABASE_PASSWORD='你的密码'

# 3. 私钥：直接用插件仓库里那对（默认就会去 ../ai-video-canvas 找）
export AVC_LICENSE_PRIVATE_KEY_PATH=../ai-video-canvas/license-private.pem

# 4. 建表 + 种子（3 个套餐 + 1 个管理员 + 本地样例数据）
bin/rails db:prepare db:seed

# 5. 自检：确认私钥和插件内置公钥是一对
bin/rails signer:check

# 6. 起服务
bin/rails server -p 3000
```

打开 <http://127.0.0.1:3000>，用 `admin@example.com` / `please-change-me` 登录
（**生产环境会强制要求 `AVC_ADMIN_PASSWORD`，不会用这个默认口令**）。

## 接上插件

在 DSH 的插件配置里把授权服务器指过来：

```yaml
- id: llm-ai-video-canvas
  config:
    licenseServerUrl: https://license.example.com
    licenseGraceDays: 7
    licenseCheckHours: 6
```

然后在后台「授权」页签发一枚码，粘贴进插件的授权页。插件会调
`POST /v1/verify`，拿回令牌并缓存 6 小时。

## HTTP API

### `POST /v1/verify`

```jsonc
// 请求
{ "key": "AVC-7QK2-M9XB-4TZN", "product": "ai-video-canvas", "force": false }

// 200
{
  "token": "eyJ2IjoxLCJzdWIiOi…",     // base64url(JSON).base64url(Ed25519 sig)
  "exp": 1799329409464,                 // 毫秒时间戳
  "plan": "pro",
  "features": { "storyboard": true, "assets": true, "generate": true,
                "timeline": true, "reverseParse": true, "routing": true },
  "maxConcurrent": 4,
  "maxShots": 2000,
  "credits": 0,
  "expired": false
}
```

| 状态码 | `error` | 什么时候 |
|---|---|---|
| 400 | `missing-key` | 授权码为空 |
| 401 | `unknown-key` | 库里没有这枚码（刻意不区分「格式错」和「不存在」） |
| 403 | `revoked` | 已撤销 |
| 403 | `suspended` | 所属账号被停机 |
| 415 | `unsupported-media-type` | 不是 `application/json` |

**到期不报错**：仍返回 200，只是 `token` 里的 `exp` 已过 —— 插件据此进入宽限期
（功能照常，并发压到 1），宽限期结束才真的关掉。

### `GET /v1/health`

```json
{ "ok": true, "product": "ai-video-canvas", "time": 1796737415 }
```

### `GET /v1/public-key`

给自己看的：核对服务器私钥和插件内置公钥是不是一对。

```json
{ "algorithm": "ed25519", "publicKey": "-----BEGIN PUBLIC KEY-----\n…" }
```

### 令牌负载（插件验签的那段 JSON）

```json
{
  "v": 1,
  "sub": "杭州光年动画",
  "plan": "pro",
  "exp": 1799329409464,
  "iat": 1796737415528,
  "features": { "storyboard": true, "assets": true, "generate": true,
                "timeline": true, "reverseParse": true, "routing": true },
  "maxConcurrent": 4,
  "maxShots": 2000,
  "credits": 0,
  "jti": "7d5f034c-10f3-466e-898c-084e45104354"
}
```

## 后台功能

| 页面 | 做什么 |
|---|---|
| 概览 | 客户数、有效授权、14 天内到期、本月撤销、24 小时校验次数 |
| 客户 | 新建/编辑客户，停机后名下所有授权一起失效 |
| 授权 | 签发、续期、撤销、恢复、换码；查看操作记录与激活来源 |
| 套餐 | 三档默认套餐，功能位/并发/镜头上限可改；改了下一次复核生效 |
| 操作记录 | 全站事件流水 |
| API 文档 | 上面那套契约的页面版 |

## 部署

见 [`docs/DEPLOY.md`](docs/DEPLOY.md)。概要：

```bash
RAILS_ENV=production \
DATABASE_HOST=127.0.0.1 DATABASE_USERNAME=avc_license DATABASE_PASSWORD=… \
AVC_LICENSE_PRIVATE_KEY_PATH=/etc/avc/license-private.pem \
AVC_ALLOWED_HOSTS=license.example.com \
SECRET_KEY_BASE=$(bin/rails secret) \
bin/rails db:prepare && bin/rails assets:precompile && bin/rails server
```

## 开发

```bash
bin/rails test              # 46 个用例：令牌格式、状态机、API 契约
bin/rails test:system       # 没有
bin/rails signer:check      # 密钥自检
bin/rails 'licenses:issue[someone@example.com,pro,365]'   # 命令行签发
bin/rails 'licenses:expiring[14]'                          # 看谁快到期了
```

测试里的签名私钥优先用同级 `ai-video-canvas/license-private.pem` —— 这样跑的
就是线上那一对密钥，并且有一条用例会真的用**插件内置公钥**验一遍我们签的令牌。
