# 令牌签名密钥（Ed25519）。
#
# 插件里内置的是**公钥**（`ai-video-canvas/src/license.ts` 的
# `LICENSE_PUBLIC_KEY_PEM`），私钥只在服务端。这里按顺序找私钥：
#
#   1. `AVC_LICENSE_PRIVATE_KEY`      —— 直接是 PEM 文本（部署时用 secret 注入，推荐）
#   2. `AVC_LICENSE_PRIVATE_KEY_PATH` —— PEM 文件路径
#   3. 仓库同级的 ai-video-canvas 目录（本地开发默认）
#
# 都找不到就直接抛 —— 宁可引起启动失败，也不要签出一堆没人能验的令牌。
class SigningKey
  class Missing < StandardError; end
  class Invalid < StandardError; end

  PEM_MARKER = "-----BEGIN PRIVATE KEY-----".freeze

  # 本地开发时可能的位置，按优先级排。插件仓库和本项目是兄弟目录；但如果有人
  # 把项目挪到别处（比如 /srv/avc-license-console），前两条仍然能通过环境变量救回来。
  DEV_CANDIDATES = [
    "../ai-video-canvas/license-private.pem",
    "../../ai-video-canvas/license-private.pem",
    "../license-private.pem"
  ].freeze

  class << self
    def private_key
      @private_key ||= load
    end

    # 给后台「自检」和 `GET /v1/public-key` 用。
    def public_key
      @public_key ||= OpenSSL::PKey.read(private_key.public_to_pem)
    end

    # 和插件内置公钥同格式的 PEM 文本（便于人工核对是否配对）。
    def public_key_pem
      public_key.public_to_pem
    end

    # 后台「自检」面板用：确认私钥是 Ed25519，且签出来的东西能验。
    def healthy?
      return false if private_key.nil?

      signature = private_key.sign(nil, "ping")
      public_key.verify(nil, signature, "ping")
    rescue StandardError
      false
    end

    # 密钥来源（给后台显示，不含秘密）：「环境变量」/「文件路径」。
    def source
      return "AVC_LICENSE_PRIVATE_KEY" if from_env_text.present?
      return "AVC_LICENSE_PRIVATE_KEY_PATH" if ENV["AVC_LICENSE_PRIVATE_KEY_PATH"].present?

      dev_key_path || "（无）"
    end

    # 重新读盘（测试注入、密钥轮换之后用）。
    def reset!
      @private_key = nil
      @public_key = nil
    end

    private

    def load
      pem = from_env_text.presence || from_env_path.presence || from_dev_default
      raise Missing, missing_message if pem.blank?

      key = OpenSSL::PKey.read(pem)
      # 插件的验证走 Node 的 Ed25519；给了别的类型（比如 RSA）它根本不会验，
      # 而失败信息只会是「令牌验签失败」，很难查。所以在这里就拦住。
      raise Invalid, "签名私钥不是 Ed25519（得到 #{key.oid}）：插件只认 Ed25519" unless key.oid == "ED25519"

      key
    rescue OpenSSL::PKey::PKeyError => e
      raise Invalid, "签名私钥读取失败：#{e.message}"
    end

    def missing_message
      <<~MSG.strip
        找不到令牌签名私钥。设置 AVC_LICENSE_PRIVATE_KEY（PEM 文本）或
        AVC_LICENSE_PRIVATE_KEY_PATH（文件路径）。本地开发默认会读：
          #{DEV_CANDIDATES.map { |path| Rails.root.join(path).expand_path }.join("\n  ")}
      MSG
    end

    def from_env_text
      text = ENV["AVC_LICENSE_PRIVATE_KEY"].to_s
      text.include?(PEM_MARKER) ? text : nil
    end

    def from_env_path
      path = ENV["AVC_LICENSE_PRIVATE_KEY_PATH"].to_s.strip
      return nil if path.empty?
      return nil unless File.exist?(File.expand_path(path))

      File.read(File.expand_path(path))
    end

    def from_dev_default
      path = dev_key_path
      path ? File.read(path) : nil
    end

    def dev_key_path
      DEV_CANDIDATES.map { |path| Rails.root.join(path).expand_path }.find(&:exist?)&.to_s
    end
  end
end
