# 首次部署：初始化套餐，并按需建一个管理员。
#
# 幂等 —— 可以反复跑（每次部署都跑一遍也无害）。样例数据只在 development 里建。
puts "== 套餐"
Plan::SEEDS.each_with_index do |(code, attrs), index|
  plan = Plan.find_or_initialize_by(code: code)
  plan.assign_attributes(attrs.merge(position: index))
  if plan.changed?
    plan.save!
    puts "   #{code.ljust(9)} #{plan.name}（新建/更新）"
  else
    puts "   #{code.ljust(9)} #{plan.name}（已是最新）"
  end
end

puts "== 管理员"
if Admin.exists?
  puts "   已有 #{Admin.count} 个管理员，跳过创建"
else
  email = ENV.fetch("AVC_ADMIN_EMAIL", "admin@example.com")
  password = ENV.fetch("AVC_ADMIN_PASSWORD") do
    if Rails.env.production?
      abort "首次部署必须设置 AVC_ADMIN_PASSWORD（否则会建出一个默认口令的账号）"
    else
      "please-change-me"
    end
  end

  admin = Admin.create!(email: email, password: password, name: ENV.fetch("AVC_ADMIN_NAME", "管理员"))
  puts "   已创建 #{admin.email}"
  puts "   口令：#{Rails.env.production? ? '（来自 AVC_ADMIN_PASSWORD）' : password}"
end

# 本地想看界面时用的样例数据。生产不建 —— 授权服务器上不该出现假客户。
if Rails.env.development? && !Account.exists?
  puts "== 样例数据（仅 development）"
  pro = Plan.find_by!(code: "pro")
  standard = Plan.find_by!(code: "standard")
  trial = Plan.find_by!(code: "trial")

  samples = [
    { name: "杭州光年动画", company: "光年动画", email: "studio@guangnian.example", plan: pro,
      expires_in: 200, key: nil },
    { name: "李工（个人）", company: nil, email: "li.gong@example.com", plan: standard,
      expires_in: 9, key: nil },
    { name: "试用 · 某 MCN", company: "MCN 测试", email: "mcn@example.com", plan: trial,
      expires_in: 3, key: nil }
  ]

  samples.each do |attrs|
    account = Account.create!(name: attrs[:name], company: attrs[:company], email: attrs[:email])
    account.licenses.create!(plan: attrs[:plan], expires_at: attrs[:expires_in].days.from_now)
    puts "   已建 #{account.name}（#{attrs[:plan].code}，#{attrs[:expires_in]} 天）"
  end
end

puts "== 完成"
