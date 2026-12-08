ENV["RAILS_ENV"] ||= "test"

require_relative "../config/environment"
require "rails/test_help"

# 签名私钥：**优先用仓库同级 ai-video-canvas 里的真实私钥**，这样整套测试跑的
# 就是线上那一对密钥；拿不到时（CI、别人 clone 下来）退回临时生成的一对，
# 除了「和插件内置公钥配对」那条用例会跳过之外，其它用例行为完全一致。
dev_key_path = SigningKey::DEV_CANDIDATES
               .map { |path| Rails.root.join(path).expand_path }
               .find(&:exist?)
if dev_key_path
  ENV["AVC_LICENSE_PRIVATE_KEY"] = dev_key_path.read
  TEST_KEY_IS_REAL = true
else
  ENV["AVC_LICENSE_PRIVATE_KEY"] = OpenSSL::PKey.generate_key("ED25519").private_to_pem
  TEST_KEY_IS_REAL = false
end
SigningKey.reset!

module ActiveSupport
  class TestCase
    # 串行跑：用例里有唯一索引/时间相关的断言，并行只会让失败信息更难读。
    # 整套 100 来个用例 3 秒内跑完，没有并行的必要。
    parallelize(workers: 1)
    self.use_transactional_tests = true

    include ActiveSupport::Testing::TimeHelpers
  end
end

class ActiveSupport::TestCase
  # 建一个账号（名字随机，避免唯一索引撞车）。
  def create_account(**attrs)
    Account.create!({ name: "测试工作室-#{SecureRandom.hex(3)}",
                      email: "#{SecureRandom.hex(6)}@example.com" }.merge(attrs))
  end

  # 建套餐（code 随机，避免和别的用例撞）。
  def create_plan(**attrs)
    Plan.create!({ code: "plan-#{SecureRandom.hex(3)}", name: "测试套餐",
                   features: { "storyboard" => true, "assets" => true, "generate" => true,
                               "timeline" => true, "reverseParse" => false, "routing" => false },
                   max_concurrent: 2, max_shots: 200, duration_days: 365 }.merge(attrs))
  end

  # 建一枚授权 + 返回它（账号和套餐都自动建好）。
  def create_license(account: nil, plan: nil, **attrs)
    account ||= create_account
    plan ||= create_plan
    License.create!({ account: account, plan: plan, expires_at: 30.days.from_now }.merge(attrs))
  end

  def create_admin(**attrs)
    Admin.create!({ email: "#{SecureRandom.hex(6)}@example.com", password: "password123" }.merge(attrs))
  end
end
