# Puma 配置。
#
# 单机部署（一台服务器 + MySQL）时的默认值：2 个 worker × 5 线程。
# 授权校验是「读 + 一次签名」，几乎不吃 CPU；瓶颈在 MySQL 的连接数上。
#
# 生产环境用：
#   RAILS_ENV=production bundle exec puma -C config/puma.rb
#
# 如果前面挂了 nginx（推荐），把 `bind` 换成 unix socket，见下面的注释。

max_threads_count = ENV.fetch("RAILS_MAX_THREADS", 5)
min_threads_count = ENV.fetch("RAILS_MIN_THREADS") { max_threads_count }
threads min_threads_count, max_threads_count

# 签发令牌是纯 CPU 的 Ed25519 运算，Ruby 有 GVL：多进程才吃得多核。
workers ENV.fetch("WEB_CONCURRENCY", 2)
preload_app!

# 服务器上监听全部网卡；本地开发默认只听回环。
# 注意：这**不等于**建议直接把它暴露到公网 —— 前面应该有 nginx/Caddy 做 TLS。
bind "tcp://#{ENV.fetch('BIND_HOST', '0.0.0.0')}:#{ENV.fetch('PORT', 3000)}"

# nginx + unix socket 的写法（记得给 nginx 用户读权限）：
# bind "unix://#{Dir.pwd}/tmp/sockets/puma.sock"

environment ENV.fetch("RAILS_ENV", "production")
pidfile ENV.fetch("PIDFILE", "tmp/pids/puma.pid")
state_path ENV.fetch("PUMA_STATE", "tmp/pids/puma.state")

# 日志：生产走 stdout，交给 journald / docker logs。
stdout_redirect ENV.fetch("PUMA_STDOUT", "log/puma.stdout.log"),
                ENV.fetch("PUMA_STDERR", "log/puma.stderr.log"),
                true

plugin :tmp_restart
