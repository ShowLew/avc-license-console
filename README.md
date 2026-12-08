# avc-license-console

**AI 视频画布插件的授权服务器** —— 管理注册用户、套餐与授权码，并对插件签发可离线验证的 Ed25519 令牌。

Rails 7.2 · MySQL 5.7+ · 服务端渲染，无前端构建链。

---

## 这个项目解决什么问题

插件 [`ai-video-canvas`](https://github.com/showlew/ai-video-canvas) 是装在用户本机的 DSH 插件。它需要回答一个问题：**这个人现在能不能用这些功能？**

天真的做法是每次操作都问服务器 —— 断网就不能用，服务器抖动就全员停摆。另一个极端是本地存个布尔开关 —— 那等于免费版。

本项目的选择是**签名的能力凭证**：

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

插件本身**不判断**「能不能用」，它只做一件事：**验签**。所有判定（套餐、功能位、并发、镜头上限、到期、撤销）都写在服务器签出去的令牌里，私钥只在服务器上。

| 决定 | 理由 |
|---|---|
| 令牌自证，不靠「联网问一句能不能用」 | 断网不能变成绕过，服务器挂了也不能让所有人一起过期 |
| 私钥只在服务器，公钥内置在插件里 | 改了本机文件也改不出功能位 |
| 库里只存授权码的 `sha256` | 数据被拖走也拿不到能用的码 |
| 到期仍签令牌（`exp` 在过去） | 插件据此进宽限期，而不是把正在剪片的人当场锁死 |

契约与插件原有的 `scripts/license-server.mjs` **逐字节一致** —— 换掉那个 Node 脚本不需要动插件一行代码。令牌用插件**内置的公钥**验签通过，已在本仓库测试中固定下来。

---

## 功能

### 后台

| 页面 | 做什么 |
|---|---|
| 概览 | 客户数、有效授权、14 天内到期、本月撤销、24 小时校验次数 |
| 客户 | 新建/编辑客户，停机后名下所有授权一起失效 |
| 授权 | 签发、续期、撤销、恢复、换码；查看操作记录与激活来源 |
| 套餐 | 三档默认套餐（trial / standard / pro），功能位、并发、镜头上限可改 |
| 操作记录 | 全站事件流水 |
| API 文档 | 上述契约的页面版 |

### API

| 端点 | 用途 |
|---|---|
| `POST /v1/verify` | 插件用授权码换取签名令牌 |
| `GET /v1/health` | 存活检查 |
| `GET /v1/public-key` | 核对服务器私钥与插件内置公钥是否配对（不含秘密） |

---

## 快速开始

**已验证组合**：Ruby 3.2.1 · Rails 7.2.4 · MySQL 5.7.20（8.x 亦可）。

```bash
# 1. 依赖（默认装进项目内 vendor/bundle，不污染全局 gem）
bundle install

# macOS + Homebrew mysql-client 需要指定 mysql_config：
#   bundle config build.mysql2 --with-mysql-config="$(brew --prefix mysql-client@5.7)/bin/mysql_config"

# 2. 数据库
mysql -uroot -p -e "CREATE DATABASE avc_license_console_development CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci"
export DATABASE_USERNAME=root DATABASE_PASSWORD='你的密码'

# 3. 私钥（Ed25519 PEM）。本地开发默认会去同级 ai-video-canvas/ 找
export AVC_LICENSE_PRIVATE_KEY_PATH=../ai-video-canvas/license-private.pem

# 4. 建表 + 种子（3 个套餐 + 1 个管理员 + 本地样例数据）
bin/rails db:prepare db:seed

# 5. 自检：确认私钥和插件内置公钥是一对
bin/rails signer:check      # 必须打印 ✅

# 6. 起服务
bin/rails server -p 3000
```

打开 <http://127.0.0.1:3000>，用 `admin@example.com` / `please-change-me` 登录。

> 生产环境 `db:seed` 会强制要求 `AVC_ADMIN_PASSWORD`，不会建出默认口令账号。

---

## 接上插件

在 DSH 插件配置里把授权服务器指过来：

```yaml
- id: llm-ai-video-canvas
  config:
    licenseServerUrl: https://license.example.com
    licenseGraceDays: 7
    licenseCheckHours: 6
```

然后在后台「授权」页签发一枚码，粘贴进插件的授权页。插件会调 `POST /v1/verify` 拿回令牌并缓存（默认 6 小时）。

---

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
| 401 | `unknown-key` | 库里没有这枚码（刻意不区分「格式错」和「不存在」，减少撞库信息） |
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

```json
{ "algorithm": "ed25519", "publicKey": "-----BEGIN PUBLIC KEY-----\n…" }
```

### 令牌负载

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

格式为 `base64url(payload) + "." + base64url(signature)`，签名是 Ed25519 对 payload 原始字节的签名。两个容易踩的点：`exp` 是**毫秒**，base64url **不带 `=` 填充**。

---

## 数据模型

```
Account ──1:N──> License ──N:1──> Plan
                    │
                    ├──1:N──> LicenseEvent      （只追加的操作记录）
                    └──1:N──> LicenseActivation （轻量激活记录，不参与判定）
```

- **Account 是客户/租户，不是登录账号。** 一个工作室可能有三枚码，共享联系方式与计费信息。
- **授权码只存 `sha256` 摘要。** 库被拖走也拿不到能用的码。代价是查不回来 —— 客户丢了码只能换码。
- **`expired` 不是存储状态**，而是 `expires_at <= now` 算出来的，避免定时任务漏跑导致「库里 active、实际早过期」的静默错误。
- **状态判定只有一个出口** `License#state`，`/v1/verify` 和页面徽章用的是同一个函数。

---

## 环境变量

| 变量 | 说明 |
|---|---|
| `DATABASE_HOST` / `DATABASE_PORT` / `DATABASE_NAME` | MySQL 连接 |
| `DATABASE_USERNAME` / `DATABASE_PASSWORD` | MySQL 凭据 |
| `DATABASE_NAME_TEST` | 测试库名 |
| `AVC_LICENSE_PRIVATE_KEY` | 私钥 PEM 文本（适合 secret 注入） |
| `AVC_LICENSE_PRIVATE_KEY_PATH` | 私钥文件路径（推荐） |
| `AVC_ADMIN_EMAIL` / `AVC_ADMIN_PASSWORD` / `AVC_ADMIN_NAME` | 首次 seed 建管理员 |
| `AVC_ALLOWED_HOSTS` | 生产 Host 白名单（防 Host 头注入） |
| `FORCE_SSL` / `COOKIE_SECURE` | 生产 TLS |
| `SECRET_KEY_BASE` | 生产会话密钥 |

私钥读取顺序：`AVC_LICENSE_PRIVATE_KEY` → `AVC_LICENSE_PRIVATE_KEY_PATH` → 同级 `ai-video-canvas/license-private.pem`。**找不到就直接抛**，不让应用以「能跑但签的令牌谁都不认」的状态起来。

完整清单见 [`.env.example`](.env.example)。

---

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

部署后第一件事：`bin/rails signer:check` 必须打印 ✅。

> **私钥绝不能进 git。** 丢了私钥 = 所有已售授权要换码；泄露私钥 = 谁都能伪造授权。

---

## 开发

```bash
bin/rails test          # 71 个用例：令牌格式、状态机、API 契约、后台流程
bin/rails zeitwerk:check
bin/rails signer:check  # 密钥自检（用插件内置公钥验一枚真令牌）
```

命令行工具：

```bash
bin/rails 'licenses:issue[someone@example.com,pro,365]'   # 签发
bin/rails 'licenses:expiring[14]'                          # 看谁快到期
bin/rails 'licenses:revoke[AVC-XXXX-XXXX-XXXX,原因]'       # 撤销
```

测试里的签名私钥优先用同级 `ai-video-canvas/license-private.pem` —— 跑的就是线上那一对密钥，并且有一条用例真的用**插件内置公钥**验一遍我们签的令牌。

---

## 目录结构

```
app/
  controllers/api/v1/licenses_controller.rb   # 插件端点（无 CSRF / 无 session）
  services/license_token.rb                   # 令牌签发（与插件逐字节对齐）
  services/license_verifier.rb                # /v1/verify 的业务应答
  services/signing_key.rb                     # 私钥加载与公钥导出
  models/license.rb                           # 状态机与动作，判定唯一出口
  assets/stylesheets/application.css          # 手写样式，无打包器
docs/
  DESIGN.md                                   # 为什么是这个形状（决策记录）
  DEPLOY.md                                   # 生产部署与密钥轮换
```

---

## 设计取舍（摘要）

详见 [`docs/DESIGN.md`](docs/DESIGN.md)。

- **不做多角色**：只有 `Admin` 一个模型，全部权限。需要分级时再加。
- **不引入前端框架**：服务端渲染 + 手写 CSS，后台是内部工具。
- **明文授权码只出现一次**：用 flash 带到详情页，刷新就没了，库里翻不到。
- **分页手写**：25 条一页，不引 kaminari。
- **不做 API 限流**：放在前置反代（nginx `limit_req`）。

---

## 还没做

诚实列出来，免得以后有人以为是 bug：

- 找回密码（管理员口令忘了只能进 console 改）
- 邮件通知（到期提醒用 `licenses:expiring` + cron 替代）
- 积分扣减记账（令牌里带 `credits`，扣减发生在插件侧）
- API 限流
- 多机部署的密钥分发

---

## License

私有项目，未授权不得使用、复制或分发。
