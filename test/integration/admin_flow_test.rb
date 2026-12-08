require "test_helper"

# 后台流程测试。
#
# 这里不测样式，只测「登录之后真的能做那些事」：建客户 → 签发 → 撤销 → 续期 →
# 换码，以及这些动作在授权上留下的痕迹。之所以值得写，是因为后台是人在用的
# 一条完整链路，任何一环（路由、参数白名单、CSRF 之外的权限）断了都只有点进去
# 才会发现。
class AdminFlowTest < ActionDispatch::IntegrationTest
  setup do
    @admin = create_admin(email: "ops@example.com", password: "secret-pass-123")
    log_in
  end

  def log_in(email: "ops@example.com", password: "secret-pass-123")
    post "/login", params: { email: email, password: password }
  end

  test "未登录访问后台会被带到登录页" do
    reset!
    get "/dashboard"

    assert_redirected_to "/login"
  end

  test "口令错则留在登录页并给出提示" do
    reset!
    post "/login", params: { email: "ops@example.com", password: "wrong-password" }

    assert_response :unprocessable_entity
    assert_match "邮箱或口令不对", response.body
  end

  test "登录后能打开全部后台页面" do
    %w[/dashboard /accounts /licenses /plans /events /api-docs].each do |path|
      get path
      assert_response :success, "#{path} 打不开"
    end
  end

  test "退出后 session 失效" do
    delete "/logout"
    assert_redirected_to "/login"

    get "/dashboard"
    assert_redirected_to "/login"
  end

  test "建客户后直接带到签发页" do
    assert_difference "Account.count", 1 do
      post "/accounts", params: { account: { name: "新客户", email: "new@example.com", status: "active" } }
    end

    account = Account.find_by!(email: "new@example.com")
    assert_redirected_to "/licenses/new?account_id=#{account.id}"
  end

  test "客户资料填错时表单回显错误而不是 500" do
    assert_no_difference "Account.count" do
      post "/accounts", params: { account: { name: "", email: "not-an-email" } }
    end

    assert_response :unprocessable_entity
  end

  test "签发授权后明文码只出现一次，库里只有摘要" do
    account = create_account
    plan = create_plan

    assert_difference "License.count", 1 do
      post "/licenses", params: { license: {
        account_id: account.id, plan_id: plan.id,
        expires_at: 30.days.from_now.strftime("%Y-%m-%dT%H:%M"),
        credits_remaining: 0
      } }
    end

    license = License.last
    assert_redirected_to "/licenses/#{license.id}"

    # 明文码走 flash 带到详情页（它是唯一一次能拿到的地方）。
    plain = flash[:plain_key]
    assert plain.present?, "签发后应把明文授权码放进 flash"

    follow_redirect!
    assert_match "这串授权码只显示这一次", response.body
    assert_equal Digest::SHA256.hexdigest(plain), license.reload.key_digest
    # 再刷新一次就没有了
    get "/licenses/#{license.id}"
    refute_match "这串授权码只显示这一次", response.body
  end

  test "签发时写的功能位覆盖会落到授权上" do
    account = create_account
    plan = create_plan(features: { "generate" => true })

    post "/licenses", params: { license: {
      account_id: account.id, plan_id: plan.id,
      expires_at: 30.days.from_now.strftime("%Y-%m-%dT%H:%M"),
      features_override: { "generate" => "0", "reverseParse" => "1" }
    } }

    license = License.last
    assert_equal false, license.effective_features["generate"]
    assert_equal true, license.effective_features["reverseParse"]
    # 表单里没动的那些不该被写成 false
    refute license.features_override.key?("timeline")
  end

  test "撤销后插件立刻拿不到令牌" do
    license = create_license
    key = license.plain_key

    post "/licenses/#{license.id}/revoke", params: { id: license.id, reason: "退款" }
    assert_redirected_to "/licenses/#{license.id}"

    assert_equal "revoked", license.reload.state
    assert_equal "退款", license.revoke_reason

    post "/v1/verify", params: { key: key }.to_json,
                       headers: { "Content-Type" => "application/json" }
    assert_response :forbidden
    assert_equal "revoked", JSON.parse(response.body)["error"]
  end

  test "续期从原本的到期时间往后加" do
    license = create_license(expires_at: 10.days.from_now)
    original = license.expires_at

    post "/licenses/#{license.id}/renew", params: { days: 30 }

    assert_in_delta original + 30.days, license.reload.expires_at, 2.seconds
  end

  test "换码会让旧码失效" do
    license = create_license
    old_key = license.plain_key

    post "/licenses/#{license.id}/rotate_key"
    assert_redirected_to "/licenses/#{license.id}"

    follow_redirect!
    assert_match "已换发新码", response.body

    assert_nil License.find_by_key(old_key)
  end

  test "恢复撤销的授权" do
    license = create_license
    license.revoke!(reason: "误操作")

    post "/licenses/#{license.id}/restore"

    assert_equal "active", license.reload.state
    assert_nil license.revoked_at
  end

  test "客户停机后名下授权全部失效" do
    account = create_account
    license = create_license(account: account)

    patch "/accounts/#{account.id}", params: { account: { name: account.name, email: account.email, status: "suspended" } }

    assert_equal "suspended", license.reload.state
  end

  test "套餐页能改功能位，改完体现在新令牌里" do
    plan = create_plan(features: { "generate" => false }, max_concurrent: 2)
    license = create_license(plan: plan)

    patch "/plans/#{plan.id}", params: { plan: {
      code: plan.code, name: plan.name, max_concurrent: 8, max_shots: 900,
      duration_days: 365, features: { "storyboard" => "1", "generate" => "1" }
    } }

    assert_redirected_to "/plans"
    payload = LicenseToken.verify(LicenseToken.issue(license.reload).token)
    assert_equal 8, payload["maxConcurrent"]
    assert_equal true, payload["features"]["generate"]
  end

  test "还有授权在用的套餐删不掉" do
    plan = create_plan
    create_license(plan: plan)

    assert_no_difference "Plan.count" do
      delete "/plans/#{plan.id}"
    end

    assert_redirected_to "/plans"
    follow_redirect!
    # restrict_with_error 会把原因写进模型 errors，控制器转成 flash alert
    assert_match(/不能删除|dependent licenses/, flash[:alert].to_s)
  end

  test "授权详情页的自检面板会指出公钥是否匹配" do
    license = create_license
    get "/licenses/#{license.id}"

    assert_response :success
    # 测试环境用的是真实私钥（有的话）或临时密钥；两种情况这里都必须能渲染
    assert_match "本地验签", response.body
  end

  test "列表能按状态和关键词过滤" do
    active = create_license
    expired = create_license(expires_at: 1.day.ago)
    revoked = create_license
    revoked.revoke!(reason: "x")

    get "/licenses", params: { state: "revoked" }
    assert_match revoked.masked_key, response.body
    refute_match active.masked_key, response.body

    get "/licenses", params: { q: expired.account.name }
    assert_match expired.masked_key, response.body
  end

  test "不存在的记录给 404 而不是 500" do
    get "/licenses/999999"
    assert_response :not_found
  end
end
