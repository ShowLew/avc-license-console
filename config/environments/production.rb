# 生产环境的启动配置。Rails 7.2 默认就够用，这里只补几处和授权服务有关的。
Rails.application.configure do
  config.enable_reloading = false
  config.eager_load = true
  config.consider_all_requests_local = false

  # 静态资源（后台的 CSS）由 nginx 或 Rails 直接给。后台是内部工具，
  # 不接 CDN，也就不需要 fingerprint 之外的优化。
  config.public_file_server.enabled = ENV.fetch("RAILS_SERVE_STATIC_FILES", "true") == "true"
  config.assets.compile = false

  config.logger = ActiveSupport::Logger.new($stdout)
                                       .tap { |logger| logger.formatter = ::Logger::Formatter.new }
                                       .then { |logger| ActiveSupport::TaggedLogging.new(logger) }
  config.log_tags = [:request_id]
  config.log_level = ENV.fetch("RAILS_LOG_LEVEL", "info")

  # 授权服务器不主动发信（没有找回密码流程），关掉更省事。
  config.action_mailer.perform_caching = false

  config.i18n.fallbacks = true
  config.active_support.report_deprecations = false
  config.active_record.dump_schema_after_migration = false
  config.active_record.verbose_query_logs = false

  # ------------------------------------------------------------------- 安全
  # 后台是自建工具，没有多租户，但会话 cookie 仍然要锁死。
  config.session_store :cookie_store, key: "_avc_license_session",
                                      secure: ENV.fetch("COOKIE_SECURE", "true") == "true",
                                      httponly: true,
                                      same_site: :lax

  # 生产必须显式列出允许的 Host（防 Host 头注入）。用环境变量配，避免上线忘了改。
  # 例：AVC_ALLOWED_HOSTS="license.example.com,10.0.0.12"
  hosts = ENV["AVC_ALLOWED_HOSTS"].to_s.split(",").map(&:strip).reject(&:empty?)
  config.hosts = hosts if hosts.any?
end
