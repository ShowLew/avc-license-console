# 一枚授权码。整个系统的中心。
#
# 设计上刻意把「授权码」和「令牌」分开：
#
#   - **授权码**（`AVC-XXXX-XXXX-XXXX`）是人抄写的，落库只存 `sha256` 摘要。
#     库被拖走也拿不到能用的码 —— 和 `scripts/license-server.mjs` 的口径一致。
#   - **令牌**是 `/v1/verify` 现签的，带到期时间、功能位、jti，由插件本地验签。
#     令牌不落库：它 6 小时就会换一枚，存了也没有意义，反而多一处泄密面。
#
# 状态机（不做软状态，只做这四种）：
#
#   active    —— 能用
#   revoked   —— 人为撤销，立刻失效，插件复核会拿到 403
#   expired   —— 到期；插件那边仍会进入宽限期（这是产品行为，不是 bug）
#   suspended —— 账号被停机，跟着停
#
# 注意：`expired` 是**算出来的**，不是存进去的（见 `state`）。存一个会过期的状态
# 字段，就得靠定时任务去翻牌，而定时任务挂了就会出现「库里写着 active、用户早已
# 到期」的静默错误。
class License < ApplicationRecord
  belongs_to :account
  belongs_to :plan

  has_many :license_events, dependent: :destroy
  has_many :activations, class_name: "LicenseActivation", dependent: :destroy

  FEATURE_KEYS = LicenseToken::FEATURE_KEYS

  STORED_STATUSES = %w[active revoked suspended].freeze

  # 授权码的字符表：去掉了 0/O/1/I 这些抄写时最容易看混的。
  KEY_ALPHABET = "ABCDEFGHJKLMNPQRSTUVWXYZ23456789".chars.freeze
  KEY_PREFIX = "AVC".freeze

  attr_reader :plain_key

  before_validation :ensure_key, on: :create
  before_validation :ensure_jti, on: :create

  store_json :features_override

  validates :key_digest, presence: true, uniqueness: true
  validates :jti, presence: true, uniqueness: true
  validates :status, inclusion: { in: STORED_STATUSES }
  validates :expires_at, presence: true
  validates :max_concurrent, numericality: { only_integer: true, greater_than: 0 }, allow_nil: true
  validates :max_shots, numericality: { only_integer: true, greater_than: 0 }, allow_nil: true
  validates :credits_remaining, numericality: { only_integer: true, greater_than_or_equal_to: 0 }

  scope :active, -> { where(status: "active").where("expires_at > ?", Time.current) }
  scope :revoked, -> { where(status: "revoked") }
  scope :expiring_soon, ->(days = 14) { active.where(expires_at: ..days.days.from_now) }
  scope :ordered, -> { order(created_at: :desc) }

  # 授权码 → 摘要。查询和写入都走这一个函数，避免两处算法漂移。
  def self.digest_key(plain)
    Digest::SHA256.hexdigest(plain.to_s.strip.upcase)
  end

  # 生成一枚新码：AVC-XXXX-XXXX-XXXX。
  def self.generate_key
    chunks = Array.new(3) { Array.new(4) { KEY_ALPHABET.sample(random: SecureRandom) }.join }
    ([KEY_PREFIX] + chunks).join("-")
  end

  # 按用户输入的授权码找授权（大小写、首尾空白都不敏感）。
  def self.find_by_key(plain)
    digest = digest_key(plain)
    return nil if digest.blank?

    find_by(key_digest: digest)
  end

  # ---------------------------------------------------------------- 状态

  # 有效状态：存的状态 + 是否过期一起算。这是页面和 API 共用的唯一出口。
  def state(now = Time.current)
    return "revoked" if status == "revoked"
    return "suspended" if status == "suspended" || account.suspends_licenses?
    return "expired" if expires_at <= now

    "active"
  end

  def usable?(now = Time.current)
    state(now) == "active"
  end

  def expired?(now = Time.current)
    expires_at <= now
  end

  def days_left(now = Time.current)
    return 0 if expired?(now)

    ((expires_at - now) / 1.day).ceil
  end

  def state_label
    { "active" => "有效", "expired" => "已到期", "revoked" => "已撤销", "suspended" => "已停机" }.fetch(state, state)
  end

  # 后台列表里的展示用：尾四位之外打码。
  def masked_key
    key_hint.presence || "（未记录尾号）"
  end

  # ---------------------------------------------------------------- 生效值
  # 授权行上的值是「覆盖」，为空就落到套餐默认值。

  def effective_features
    Plan::DEFAULT_FEATURES.index_with do |key|
      override = features_override.to_h.stringify_keys[key]
      override.nil? ? plan.normalized_features[key] == true : ActiveModel::Type::Boolean.new.cast(override) == true
    end
  end

  def effective_max_concurrent
    max_concurrent.presence || plan.max_concurrent
  end

  def effective_max_shots
    max_shots.presence || plan.max_shots
  end

  def plan_code
    plan.code
  end

  # 令牌里的 jti：撤销/换代时换掉（插件拿旧令牌也没关系，它只看 exp）。
  def jti
    self[:jti]
  end

  # ---------------------------------------------------------------- 动作
  # 所有状态变更都走这里，顺带写事件 —— 后台的「操作记录」才不会漏。

  # 撤销：立即失效。可选 `regenerate: true` 顺手换一枚新码（老码彻底作废）。
  def revoke!(reason: nil, actor: nil)
    transaction do
      update!(status: "revoked", revoked_at: Time.current, revoke_reason: reason.presence)
      log_event!("revoked", actor: actor, note: reason.presence)
    end
  end

  def restore!(expires_at: nil, actor: nil)
    transaction do
      attrs = { status: "active", revoked_at: nil, revoke_reason: nil }
      attrs[:expires_at] = expires_at if expires_at.present?
      update!(attrs)
      log_event!("restored", actor: actor)
    end
  end

  # 续期：从「现在」和「原到期时间」里取更晚的那个往后加，避免把还没到期的
  # 时间抹掉（很多人会提前续费）。
  def renew!(days: nil, actor: nil)
    span = (days.presence || plan.duration_days).to_i
    base = [expires_at, Time.current].max
    transaction do
      update!(expires_at: base + span.days, status: "active", revoked_at: nil, revoke_reason: nil)
      log_event!("renewed", actor: actor, note: "延长 #{span} 天")
    end
  end

  # 换码：把 key_digest 换成新码，旧码立即作废。给「码泄露了」这种情况用。
  def rotate_key!(actor: nil)
    transaction do
      plain = self.class.generate_key
      update!(key_digest: self.class.digest_key(plain), key_hint: "…#{plain.last(4)}")
      log_event!("key_rotated", actor: actor)
      @plain_key = plain
      plain
    end
  end

  # 记一次成功校验（/v1/verify）。故意用 update_columns：这条路径要快，
  # 而且不需要跑校验和回调。
  def touch_verified!(now = Time.current)
    self.class.where(id: id).update_all(
      ["last_verified_at = ?, verify_count = verify_count + 1, updated_at = updated_at", now]
    )
  end

  def log_event!(kind, actor: nil, note: nil, metadata: nil)
    license_events.create!(kind: kind, actor: actor, note: note, metadata: metadata || {})
  end

  def to_s
    "#{masked_key}（#{account&.name}）"
  end

  private

  def ensure_key
    return if key_digest.present?

    plain = self.class.generate_key
    self.key_digest = self.class.digest_key(plain)
    self.key_hint = "…#{plain.last(4)}"
    @plain_key = plain
  end

  def ensure_jti
    self.jti ||= SecureRandom.uuid
  end
end
