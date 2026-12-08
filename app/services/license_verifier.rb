# `/v1/verify` 的业务应答。
#
# 这个类是**接口契约的唯一实现**，路由只做解析和序列化。把它独立出来是为了：
#
#   1. 每一种失败都能单独测（授权码不存在 / 撤销 / 到期 / 停机 / 产品不匹配）。
#   2. 插件侧的 `license.ts` 只认 `token` + 几个冗余字段，多给字段无害；少给
#      `token` 就等于拒绝 —— 这里刻意在成功时才写 token，失败时绝不带。
#
# 契约（和 `ai-video-canvas/scripts/license-server.mjs` 完全一致，插件不需要改）：
#
#   200 { token, exp, plan, features, maxConcurrent }   ← 成功（可能已过期，见下）
#   400 { error: "missing-key" }
#   401 { error: "unknown-key" }
#   403 { error: "revoked" | "suspended" }
#   404 非此路径
#
# **到期也回 200**：这是插件那边的产品决定 —— 它拿回一枚 exp 已过的令牌，进入
# 宽限期（功能照常 + 并发压到 1），而不是当场把用户锁死。所以这里只签、不拒。
class LicenseVerifier
  Result = Data.define(:status, :body, :license, :reason)

  attr_reader :request

  def initialize(request)
    @request = request
  end

  def call(raw_key:, product: nil, force: false)
    key = raw_key.to_s.strip
    return failure(400, "missing-key", message: "授权码不能为空") if key.empty?

    license = License.includes(:account, :plan).find_by_key(key)

    if license.nil?
      # 故意不区分「码不存在」和「码格式不对」：给撞库的人的信息越少越好。
      record_unknown_key(key)
      return failure(401, "unknown-key", message: "授权码不存在")
    end

    case license.state
    when "revoked"
      license.log_event!("verify_failed", note: "撤销后校验")
      return failure(403, "revoked", message: "授权码已被撤销", license: license)
    when "suspended"
      license.log_event!("verify_failed", note: "停机账号校验")
      return failure(403, "suspended", message: "账号已停机，请联系客服", license: license)
    end

    # 到期仍然签令牌 —— 见类注释。
    token = LicenseToken.issue(license)
    license.touch_verified!
    LicenseActivation.touch!(license, request)
    license.log_event!("verified", note: force ? "强制复核" : nil,
                                  metadata: { "ip" => request.remote_ip, "product" => product })

    Result.new(
      status: 200,
      body: {
        token: token.token,
        exp: token.payload["exp"],
        plan: token.payload["plan"],
        features: token.payload["features"],
        maxConcurrent: token.payload["maxConcurrent"],
        # 插件当前不读下面两个，但它们是同一份契约的冗余位 —— 后台自检和
        # 以后的插件版本会用到，多给不会破坏兼容。
        maxShots: token.payload["maxShots"],
        credits: token.payload["credits"],
        expired: license.expired?
      },
      license: license,
      reason: license.expired? ? "expired" : nil
    )
  end

  private

  def failure(status, error, message:, license: nil)
    Result.new(status: status, body: { error: error, message: message }, license: license, reason: error)
  end

  # 有人拿不存在的码来敲门 —— 这是安全信号，但也不能让它变成无限增长的写。
  # 这里只打日志：真正的频控交给前置的反代 / rack-attack，不在应用层做半套。
  def record_unknown_key(key)
    Rails.logger.warn(
      "[license] unknown-key hint=…#{key.last(4)} ip=#{request.remote_ip} ua=#{request.user_agent.to_s.first(80).inspect}"
    )
  end
end
