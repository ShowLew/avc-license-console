# 签发授权令牌。
#
# 令牌格式**必须**和插件侧 `ai-video-canvas/src/license.ts` 的 `verifyToken`
# 逐字节对齐 —— 那边用的是：
#
#   body = base64url(JSON.stringify(payload))      // 无空格，UTF-8
#   sig  = Ed25519_sign(body)                      // 对 body 的 UTF-8 字节签名
#   token = "#{body}.#{base64url(sig)}"            // base64url 不带 "=" 填充
#
# payload 的字段也照抄那边 `LicenseTokenPayload`：v / sub / plan / exp / iat /
# features / maxConcurrent / maxShots / credits / jti。
#
# 两处容易踩的坑：
#
#   1. `exp` 是**毫秒**时间戳（JS 的 Date.now()），不是秒。写错了插件会认为
#      令牌在 1970 年就过期，而且不会有任何明显报错。
#   2. base64url 不能带填充的 "="，Node 的 Buffer.toString('base64url') 不带。
#
# @see https://github.com/…/ai-video-canvas/blob/main/src/license.ts
class LicenseToken
  # 插件的功能位，顺序和 `FEATURE_KEYS`（protocol.ts）一致。
  FEATURE_KEYS = %w[storyboard assets generate timeline reverseParse routing].freeze

  # 和插件一致的 payload 版本号。
  PAYLOAD_VERSION = 1

  # 令牌里的到期时间精度是毫秒：插件用 `payload.exp > Date.now()` 判断。
  MS_PER_DAY = 24 * 60 * 60 * 1000

  class MissingKey < StandardError; end
  class MalformedKey < StandardError; end

  Result = Data.define(:token, :payload)

  class << self
    # 签一枚令牌。返回 Result（token + 解码后的 payload，后者给后台显示用）。
    def issue(license, now: Time.current)
      new(license, now: now).issue
    end

    # 本地验签 —— 后台的「自检」用，以及测试里确认签出来的东西插件能验。
    def verify(token, public_key: nil)
      key = public_key || SigningKey.public_key
      body, signature = token.to_s.split(".", 2)
      return nil if body.blank? || signature.blank?

      ok = key.verify(nil, decode_base64url(signature), body)
      return nil unless ok

      payload = JSON.parse(decode_base64url(body).force_encoding(Encoding::UTF_8))
      payload.is_a?(Hash) ? payload : nil
    rescue OpenSSL::PKey::PKeyError, JSON::ParserError
      nil
    end

    def encode_base64url(bytes)
      Base64.urlsafe_encode64(bytes, padding: false)
    end

    def decode_base64url(text)
      Base64.urlsafe_decode64(text)
    end
  end

  def initialize(license, now: Time.current)
    @license = license
    @now = now
  end

  def issue
    Result.new(token: "#{body}.#{signature}", payload: payload)
  end

  # 令牌负载。字段顺序也照抄 JS 里的对象字面量顺序 —— 无所谓，但 diff 起来舒服。
  def payload
    {
      "v" => PAYLOAD_VERSION,
      "sub" => payload_subject,
      "plan" => @license.plan_code,
      "exp" => expires_at_ms,
      "iat" => (@now.to_f * 1000).round,
      "features" => features,
      "maxConcurrent" => @license.effective_max_concurrent,
      "maxShots" => @license.effective_max_shots,
      "credits" => @license.credits_remaining,
      "jti" => @license.jti
    }
  end

  private

  def payload_subject
    @license.account&.name.to_s.strip.presence || "未命名买家"
  end

  # 签名者写的是 `JSON.stringify(payload)` —— Ruby 的 to_json 同样不产生空格，
  # 但键会按插入顺序输出，所以上面那段的顺序就是最终字节序。
  def body
    @body ||= self.class.encode_base64url(JSON.generate(payload))
  end

  def signature
    @signature ||= self.class.encode_base64url(SigningKey.private_key.sign(nil, body))
  end

  # 到期时间：毫秒。没有到期时间就按「立即过期」签 —— 后台不许出现无限期授权。
  def expires_at_ms
    expires = @license.expires_at
    raise MalformedKey, "授权 #@license 没有到期时间" if expires.nil?

    (expires.to_f * 1000).round
  end

  # 功能位：套餐默认 + 授权行上的逐项覆盖。缺的键一律 false（插件的口径）。
  def features
    effective = @license.effective_features
    FEATURE_KEYS.index_with { |key| effective[key.to_s] == true || effective[key.to_sym] == true }
  end
end
