require "test_helper"

# 令牌是最不能出错的一层：格式错了插件就不认，而且不会有任何明显报错。
class LicenseTokenTest < ActiveSupport::TestCase
  test "签出的令牌能被本机公钥验签" do
    license = create_license
    result = LicenseToken.issue(license)

    payload = LicenseToken.verify(result.token)
    assert_not_nil payload, "自签的令牌居然验不过"
    assert_equal 1, payload["v"]
    assert_equal license.account.name, payload["sub"]
    assert_equal license.plan.code, payload["plan"]
    assert_equal license.jti, payload["jti"]
  end

  test "exp 是毫秒时间戳（插件用 Date.now() 比）" do
    license = create_license(expires_at: Time.utc(2030, 1, 2, 3, 4, 5))
    payload = LicenseToken.verify(LicenseToken.issue(license).token)

    expected = (Time.utc(2030, 1, 2, 3, 4, 5).to_f * 1000).round
    assert_equal expected, payload["exp"]
    assert payload["exp"] > 1_000_000_000_000, "看起来像秒级时间戳，插件会当成 1970 年"
  end

  test "令牌格式是 base64url(JSON).base64url(sig)，不带 = 填充" do
    token = LicenseToken.issue(create_license).token
    body, signature = token.split(".")

    assert_not_nil signature
    refute_includes body, "="
    refute_includes signature, "="
    refute_includes body, "+"
    refute_includes body, "/"
    assert_equal 64, LicenseToken.decode_base64url(signature).bytesize, "Ed25519 签名固定 64 字节"
  end

  test "改一个字节就验不过" do
    token = LicenseToken.issue(create_license).token
    body, signature = token.split(".")
    tampered = "#{body}.#{signature[0..-2]}#{signature[-1] == 'A' ? 'B' : 'A'}"

    assert_nil LicenseToken.verify(tampered)
  end

  test "换一对密钥就验不过（插件内置公钥因此有意义）" do
    token = LicenseToken.issue(create_license).token
    other = OpenSSL::PKey.read(OpenSSL::PKey.generate_key("ED25519").public_to_pem)

    assert_nil LicenseToken.verify(token, public_key: other)
  end

  test "功能位取套餐默认值，缺的键是 false" do
    plan = create_plan(features: { "storyboard" => true, "generate" => true })
    license = create_license(plan: plan)

    features = LicenseToken.verify(LicenseToken.issue(license).token)["features"]
    assert_equal true, features["storyboard"]
    assert_equal true, features["generate"]
    assert_equal false, features["timeline"]
    assert_equal 6, features.size
  end

  test "授权行上的覆盖优先于套餐" do
    plan = create_plan(features: { "generate" => true })
    license = create_license(plan: plan, features_override: { "generate" => false, "reverseParse" => true })

    features = LicenseToken.verify(LicenseToken.issue(license).token)["features"]
    assert_equal false, features["generate"]
    assert_equal true, features["reverseParse"]
  end

  test "并发与镜头上限也走覆盖 → 套餐的优先级" do
    plan = create_plan(max_concurrent: 2, max_shots: 200)
    plain = create_license(plan: plan)
    overridden = create_license(plan: plan, max_concurrent: 8, max_shots: 5_000)

    assert_equal 2, LicenseToken.verify(LicenseToken.issue(plain).token)["maxConcurrent"]
    payload = LicenseToken.verify(LicenseToken.issue(overridden).token)
    assert_equal 8, payload["maxConcurrent"]
    assert_equal 5_000, payload["maxShots"]
  end

  test "没有到期时间的授权签不出来（不允许无限期）" do
    license = create_license
    license.expires_at = nil

    assert_raises(LicenseToken::MalformedKey) { LicenseToken.issue(license) }
  end

  test "载荷里包含积分余额，且为整数" do
    license = create_license(credits_remaining: 1_200)
    assert_equal 1_200, LicenseToken.verify(LicenseToken.issue(license).token)["credits"]
  end
end
