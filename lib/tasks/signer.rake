# 令牌签名自检。
#
#   bin/rails signer:check
#
# 部署完第一件事就跑它：确认私钥读得到、是 Ed25519、签出来的令牌能被
# **插件内置的公钥**验过。这一步不过，插件那边只会说「令牌验签失败」，
# 没有这条命令就得人肉翻 Node 代码。
namespace :signer do
  desc "检查令牌签名私钥，并用插件内置公钥验证一枚样例令牌"
  task check: :environment do
    begin
      SigningKey.private_key
    rescue SigningKey::Missing, SigningKey::Invalid => e
      abort "❌ #{e.message}"
    end

    puts "私钥来源：#{SigningKey.source}"
    puts "公钥：\n#{SigningKey.public_key_pem}"

    plugin_pem_path = Rails.root.join("test/fixtures/files/plugin_public_key.pem")
    if plugin_pem_path.exist?
      plugin_key = OpenSSL::PKey.read(plugin_pem_path.read)
      # 造一枚真令牌（用数据库里第一枚授权，没有就造一个内存对象）。
      license = License.first
      if license.nil?
        puts "数据库里还没有授权码，跳过令牌比对（先签发一枚再跑一次）"
      else
        token = LicenseToken.issue(license)
        body, signature = token.token.split(".")
        ok = plugin_key.verify(nil, LicenseToken.decode_base64url(signature), body)
        puts ok ? "✅ 插件内置公钥验过了本服务签的令牌" : "❌ 插件验不过！私钥和插件里的公钥不是一对"
        exit(ok ? 0 : 1)
      end
    else
      puts "（没有 test/fixtures/files/plugin_public_key.pem，跳过插件侧比对）"
    end
  end
end

namespace :licenses do
  desc "在命令行签一枚授权码：bin/rails 'licenses:issue[账号邮箱,套餐码,天数]'"
  task :issue, [:email, :plan, :days] => :environment do |_task, args|
    email = args[:email] or abort "用法：bin/rails 'licenses:issue[账号邮箱,套餐码,天数]'"
    plan = Plan.find_by!(code: args[:plan] || "standard")
    days = (args[:days] || plan.duration_days).to_i

    account = Account.find_or_create_by!(email: email) do |record|
      record.name = email.split("@").first
    end
    license = account.licenses.create!(plan: plan, expires_at: days.days.from_now)

    puts "账号：#{account.name} <#{account.email}>"
    puts "套餐：#{plan.code}（#{plan.name}），#{days} 天"
    puts "授权码：#{license.plain_key}"
    puts "（这串只在这一次显示，库里只有摘要）"
  end

  desc "列出即将到期的授权：bin/rails 'licenses:expiring[天数]'"
  task :expiring, [:days] => :environment do |_task, args|
    days = (args[:days] || 14).to_i
    rows = License.active.where(expires_at: ..days.days.from_now).includes(:account, :plan)
    if rows.empty?
      puts "未来 #{days} 天没有到期的授权。"
    else
      rows.order(:expires_at).each do |license|
        puts format("%-28s %-10s %s（剩 %d 天）", license.account.name, license.plan.code,
                    license.expires_at.to_fs(:db), license.days_left)
      end
    end
  end

  desc "撤销一枚授权码：bin/rails 'licenses:revoke[授权码,原因]'"
  task :revoke, [:key, :reason] => :environment do |_task, args|
    license = License.find_by_key(args[:key])
    abort "没有这枚授权码" if license.nil?

    license.revoke!(reason: args[:reason] || "命令行撤销")
    puts "已撤销 #{license.masked_key}（#{license.account.name}）"
  end
end
