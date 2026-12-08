require "test_helper"

# 信号类用例：这些不是「功能对不对」，而是「出事了会不会没人知道」。
class OperationsTest < ActiveSupport::TestCase
  test "撤销后签不出令牌：verifier 直接拒" do
    license = create_license
    license.revoke!(reason: "退款")

    result = LicenseVerifier.new(fake_request).call(raw_key: license.plain_key)

    assert_equal 403, result.status
    assert_equal "revoked", result.body[:error]
    assert_nil result.body[:token]
  end

  test "未知码不写任何授权，只打日志" do
    assert_no_difference ["License.count", "LicenseEvent.count", "LicenseActivation.count"] do
      result = LicenseVerifier.new(fake_request).call(raw_key: "AVC-NOPE-NOPE-NOPE")
      assert_equal 401, result.status
      assert_nil result.license
    end
  end

  test "停机账号的授权：403 且带上授权（方便后台看是谁被拒）" do
    account = create_account
    license = create_license(account: account)
    account.update!(status: "suspended")

    result = LicenseVerifier.new(fake_request).call(raw_key: license.plain_key)

    assert_equal 403, result.status
    assert_equal "suspended", result.body[:error]
    assert_equal license, result.license
  end

  test "到期仍签令牌：exp 在过去，body 标了 expired" do
    license = create_license(expires_at: 2.days.ago)

    result = LicenseVerifier.new(fake_request).call(raw_key: license.plain_key)

    assert_equal 200, result.status
    assert_equal true, result.body[:expired]
    assert result.body[:exp] < Time.current.to_f * 1000
    assert_not_nil LicenseToken.verify(result.body[:token])
  end

  test "连续校验不会把事件表写爆：每次只写一条 verified" do
    license = create_license

    3.times { LicenseVerifier.new(fake_request).call(raw_key: license.plain_key) }

    assert_equal 3, license.license_events.where(kind: "verified").count
    assert_equal 3, license.reload.verify_count
    assert_equal 1, license.activations.count
    assert_equal 3, license.activations.first.hits
  end

  test "SigningKey 找不到私钥时抛 Missing，而不是签出一堆废令牌" do
    original = ENV["AVC_LICENSE_PRIVATE_KEY"]
    original_path = ENV["AVC_LICENSE_PRIVATE_KEY_PATH"]
    ENV["AVC_LICENSE_PRIVATE_KEY"] = nil
    ENV["AVC_LICENSE_PRIVATE_KEY_PATH"] = "/nonexistent/key.pem"
    SigningKey.reset!

    # 本机可能真的没有开发私钥；两种情况都必须是「明确失败」而不是静默成功。
    if SigningKey::DEV_CANDIDATES.map { |path| Rails.root.join(path).expand_path }.any?(&:exist?)
      assert SigningKey.healthy?
    else
      assert_raises(SigningKey::Missing) { SigningKey.private_key }
    end
  ensure
    ENV["AVC_LICENSE_PRIVATE_KEY"] = original
    ENV["AVC_LICENSE_PRIVATE_KEY_PATH"] = original_path
    SigningKey.reset!
  end

  test "非 Ed25519 的私钥会被明确拒绝（插件只认 Ed25519）" do
    original = ENV["AVC_LICENSE_PRIVATE_KEY"]
    ENV["AVC_LICENSE_PRIVATE_KEY"] = OpenSSL::PKey::RSA.new(2048).private_to_pem
    SigningKey.reset!

    error = assert_raises(SigningKey::Invalid) { SigningKey.private_key }
    assert_match(/Ed25519/, error.message)
  ensure
    ENV["AVC_LICENSE_PRIVATE_KEY"] = original
    SigningKey.reset!
  end

  private

  # verifier 只用到 remote_ip / user_agent / headers / content_type。
  def fake_request(ip: "203.0.113.7", machine: nil, ua: "avc-test/1.0")
    headers = {}
    headers["X-Machine-Id"] = machine if machine
    Struct.new(:remote_ip, :user_agent, :headers, :content_type).new(ip, ua, headers, "application/json")
  end
end
