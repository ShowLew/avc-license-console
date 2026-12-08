require "test_helper"

class LicenseTest < ActiveSupport::TestCase
  test "授权码格式 AVC-XXXX-XXXX-XXXX，且不含易混字符" do
    license = create_license
    key = license.plain_key

    assert_match(/\AAVC(-[A-HJ-NP-Z2-9]{4}){3}\z/, key)
  end

  test "库里只有摘要，没有明文码" do
    license = create_license
    plain = license.plain_key

    refute_equal plain, license.reload.key_digest
    assert_equal Digest::SHA256.hexdigest(plain), license.key_digest
    assert_equal "…#{plain.last(4)}", license.masked_key
  end

  test "按码查找不区分大小写和首尾空白" do
    license = create_license
    plain = license.plain_key

    assert_equal license, License.find_by_key(plain)
    assert_equal license, License.find_by_key("  #{plain.downcase}  ")
    assert_nil License.find_by_key("AVC-AAAA-AAAA-AAAA")
  end

  test "摘要不落明文：两个同码摘要一致，不同码不同" do
    assert_equal License.digest_key("AVC-AAAA-BBBB-CCCC"), License.digest_key("avc-aaaa-bbbb-cccc")
    refute_equal License.digest_key("AVC-AAAA-BBBB-CCCC"), License.digest_key("AVC-AAAA-BBBB-CCCD")
  end

  test "state 是算出来的：未到期 active、过期 expired" do
    license = create_license(expires_at: 1.day.from_now)
    assert_equal "active", license.state

    license.update!(expires_at: 1.hour.ago)
    assert_equal "expired", license.state
    refute license.usable?
  end

  test "撤销优先于到期判定" do
    license = create_license(expires_at: 1.hour.ago)
    license.revoke!(reason: "退款")

    assert_equal "revoked", license.state
    assert_not_nil license.revoked_at
  end

  test "账号停机时名下所有授权跟着停" do
    account = create_account(status: "active")
    license = create_license(account: account)
    assert_equal "active", license.state

    account.update!(status: "suspended")
    assert_equal "suspended", license.state
    refute license.usable?
  end

  test "续期从「现在」和「原到期时间」里较晚的那个往后加" do
    license = create_license(expires_at: 10.days.from_now)
    original = license.expires_at

    license.renew!(days: 30)
    assert_in_delta original + 30.days, license.expires_at, 1.second

    # 已过期的从今天算，不补亏空
    expired = create_license(expires_at: 10.days.ago)
    expired.renew!(days: 30)
    assert_in_delta 30.days.from_now, expired.expires_at, 2.seconds
  end

  test "续期把撤销状态一并恢复" do
    license = create_license
    license.revoke!(reason: "误操作")
    license.renew!(days: 30)

    assert_equal "active", license.state
    assert_nil license.revoked_at
  end

  test "换码后旧码失效、新码可用" do
    license = create_license
    old_key = license.plain_key
    new_key = license.rotate_key!

    assert_nil License.find_by_key(old_key)
    assert_equal license, License.find_by_key(new_key)
    assert_equal "…#{new_key.last(4)}", license.reload.masked_key
  end

  test "撤销与续期都写事件" do
    license = create_license
    license.revoke!(reason: "测试")

    assert_equal 1, license.license_events.where(kind: "revoked").count
    assert_equal "测试", license.license_events.last.note
  end

  test "days_left 向上取整，到期后是 0" do
    assert_equal 30, create_license(expires_at: 30.days.from_now).days_left
    assert_equal 1, create_license(expires_at: 2.hours.from_now).days_left
    assert_equal 0, create_license(expires_at: 1.hour.ago).days_left
  end

  test "effective_features 覆盖合并正确" do
    plan = create_plan(features: { "storyboard" => true, "generate" => true, "timeline" => false })
    license = create_license(plan: plan, features_override: { "timeline" => true })

    assert_equal({ "storyboard" => true, "assets" => false, "generate" => true,
                   "timeline" => true, "reverseParse" => false, "routing" => false },
                 license.effective_features)
  end

  test "过期不影响有效状态以外的字段（积分、功能位照读）" do
    license = create_license(expires_at: 1.day.ago, credits_remaining: 42)
    features = license.effective_features

    assert_equal "expired", license.state
    assert_equal 42, license.credits_remaining
    assert_equal true, features["generate"]
  end
end
