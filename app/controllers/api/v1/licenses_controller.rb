# 插件对接的三个端点。**无 CSRF、无 session、无 cookie**。
#
# 之所以继承 `ActionController::API`：插件是 Node 侧的 fetch，不带 cookie 也不带
# CSRF token；用 `ActionController::Base` 就得一个个 `skip_before_action`，
# 漏掉一个就是 422。
#
# 全部是 JSON 进出，错误也一律 JSON —— 插件那边 `response.json()` 的失败分支
# 依赖 `{ error, message }` 这个形状。
class Api::V1::LicensesController < ActionController::API
  before_action :require_json

  # POST /v1/verify
  def verify
    result = verifier.call(
      raw_key: params[:key],
      product: params[:product],
      force: params[:force] == true
    )

    # 失败也记在授权上，后台才能看到「这枚码一直在被拒」。撤销/停机的原因在
    # verifier 里已经写过一次，这里别再写一遍。
    if result.license && result.status != 200 && %w[revoked suspended].exclude?(result.reason)
      result.license.log_event!("verify_failed", note: result.reason, actor: nil)
    end

    render json: result.body, status: result.status
  end

  # GET /v1/health
  def health
    render json: { ok: true, product: "ai-video-canvas", time: Time.current.to_i }
  end

  # GET /v1/public-key —— 让自建部署方核对「服务器这把私钥」和「插件里那把公钥」
  # 是不是一对。不含任何秘密。
  def public_key
    render json: { algorithm: "ed25519", publicKey: SigningKey.public_key_pem }
  end

  private

  def verifier
    @verifier ||= LicenseVerifier.new(request)
  end

  # 插件发的是 `content-type: application/json`；如果不带，params 会全空，
  # 报出去的错误就成了「缺少授权码」—— 会让人查错方向。
  def require_json
    return if request.content_type.to_s.include?("json") || request.get?

    render json: { error: "unsupported-media-type", message: "请求必须是 application/json" },
           status: :unsupported_media_type
  end
end
