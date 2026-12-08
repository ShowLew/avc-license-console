require "test_helper"

# 插件契约测试。这里的每一条都对应 `ai-video-canvas/src/license.ts` 里的一段行为，
# 改动任何一个字段都会让某个用例红 —— 这就是这组测试存在的理由。
class ApiVerifyTest < ActionDispatch::IntegrationTest
  setup do
    @license = create_license
    @key = @license.plain_key
  end

  # 允许两种调用风格：post_verify(key: "…") 和 post_verify({ key: "…" }, headers: {…})。
  # （Ruby 3 里前者会被收成关键字参数，单写一个位置参数是接不住的。）
  def post_verify(body = nil, headers: {}, **fields)
    payload = body.presence || fields
    post "/v1/verify", params: payload.to_json,
                       headers: { "Content-Type" => "application/json" }.merge(headers)
    JSON.parse(response.body)
  end

  test "正确的授权码换回一枚可验签的令牌" do
    body = post_verify(key: @key)

    assert_response :ok
    assert body["token"].present?
    payload = LicenseToken.verify(body["token"])
    assert_not_nil payload
    assert_equal @license.account.name, payload["sub"]
  end

  test "响应里的冗余字段和令牌内一致" do
    body = post_verify(key: @key)
    payload = LicenseToken.verify(body["token"])

    assert_equal payload["exp"], body["exp"]
    assert_equal payload["plan"], body["plan"]
    assert_equal payload["maxConcurrent"], body["maxConcurrent"]
    assert_equal payload["features"], body["features"]
  end

  test "响应字段名是 camelCase（插件按这些名字读）" do
    body = post_verify(key: @key)

    assert body.key?("maxConcurrent"), "插件读的是 maxConcurrent"
    assert body.key?("token")
    refute body.key?("max_concurrent")
  end

  test "空授权码 → 400 missing-key" do
    body = post_verify(key: "")

    assert_response :bad_request
    assert_equal "missing-key", body["error"]
  end

  test "缺 key 字段 → 400 missing-key" do
    body = post_verify({})

    assert_response :bad_request
    assert_equal "missing-key", body["error"]
  end

  test "不存在的码 → 401 unknown-key，且不返回 token" do
    body = post_verify(key: "AVC-AAAA-AAAA-AAAA")

    assert_response :unauthorized
    assert_equal "unknown-key", body["error"]
    assert_nil body["token"]
  end

  test "撤销的码 → 403 revoked" do
    @license.revoke!(reason: "退款")
    body = post_verify(key: @key)

    assert_response :forbidden
    assert_equal "revoked", body["error"]
    assert_nil body["token"]
  end

  test "账号停机的码 → 403 suspended" do
    @license.account.update!(status: "suspended")
    body = post_verify(key: @key)

    assert_response :forbidden
    assert_equal "suspended", body["error"]
  end

  test "到期的码仍然 200 并签出已过期令牌（插件据此进宽限期）" do
    @license.update!(expires_at: 3.days.ago)
    body = post_verify(key: @key)

    assert_response :ok
    payload = LicenseToken.verify(body["token"])
    assert_not_nil payload, "到期也要签，否则插件拿不到宽限期信息"
    assert payload["exp"] < Time.current.to_f * 1000
    assert_equal true, body["expired"]
  end

  test "校验成功后刷新 last_verified_at 和 verify_count" do
    assert_nil @license.last_verified_at

    post_verify(key: @key)

    @license.reload
    assert_not_nil @license.last_verified_at
    assert_equal 1, @license.verify_count
  end

  test "校验成功写一条 verified 事件" do
    post_verify(key: @key)

    assert_equal 1, @license.license_events.where(kind: "verified").count
  end

  test "校验失败也写事件，后台才看得见被拒" do
    @license.revoke!(reason: "退款")
    post_verify(key: @key)

    assert_equal 1, @license.license_events.where(kind: "verify_failed").count
  end

  test "记录激活来源（ip 指纹）" do
    post_verify(key: @key)

    assert_equal 1, @license.activations.count
    assert_equal 1, @license.activations.first.hits
  end

  test "重复校验不产生新的激活记录，只累加 hits" do
    post_verify(key: @key)
    post_verify(key: @key)

    assert_equal 1, @license.activations.count
    assert_equal 2, @license.activations.first.reload.hits
  end

  test "X-Machine-Id 决定指纹（不同机器分开记）" do
    post_verify({ key: @key }, headers: { "X-Machine-Id" => "machine-a" })
    post_verify({ key: @key }, headers: { "X-Machine-Id" => "machine-b" })

    assert_equal 2, @license.activations.count
  end

  test "过期不阻止激活记录（宽限期也还能用）" do
    @license.update!(expires_at: 1.day.ago)
    post_verify(key: @key)

    assert_equal 1, @license.activations.count
  end

  test "health 端点" do
    get "/v1/health"

    assert_response :ok
    body = JSON.parse(response.body)
    assert_equal true, body["ok"]
    assert_equal "ai-video-canvas", body["product"]
  end

  test "public-key 端点只给公钥，不给私钥" do
    get "/v1/public-key"

    assert_response :ok
    body = JSON.parse(response.body)
    assert_equal "ed25519", body["algorithm"]
    assert_includes body["publicKey"], "BEGIN PUBLIC KEY"
    refute_includes body["publicKey"], "PRIVATE"
  end

  test "public-key 返回的是当前签名密钥对应的公钥" do
    get "/v1/public-key"
    server_key = JSON.parse(response.body)["publicKey"]

    assert_equal SigningKey.public_key_pem.strip, server_key.strip
  end

  # 插件内置公钥必须能在本机验过我们签的令牌 —— 这条用例把「Rails 和 Node 两侧
  # 的签名/验签是否真的兼容」钉在 CI 里，而不是靠上线前手动点一遍。
  test "插件内置公钥能验过本服务签出的令牌" do
    skip "没有真实私钥（CI 环境），跳过与插件内置公钥的配对自检" unless TEST_KEY_IS_REAL

    token = LicenseToken.issue(@license).token
    plugin_pem = File.read(Rails.root.join("test/fixtures/files/plugin_public_key.pem"))
    plugin_key = OpenSSL::PKey.read(plugin_pem)

    body, signature = token.split(".")
    assert plugin_key.verify(nil, LicenseToken.decode_base64url(signature), body),
           "插件验不过本服务签的令牌：签名格式或密钥不匹配"
  end

  test "不支持非 JSON 请求（免得报成缺少授权码）" do
    post "/v1/verify", params: "key=#{@key}", headers: { "Content-Type" => "application/x-www-form-urlencoded" }
    body = JSON.parse(response.body)

    assert_response :unsupported_media_type
    assert_equal "unsupported-media-type", body["error"]
  end

  test "未知路径不会误打到校验逻辑" do
    get "/v1/verify"

    assert_response :not_found
  end
end
