# 一个客户 / 租户。
#
# 一个账号下可以有多枚授权码（不同项目、不同工作室成员共用一台机器、或者一个
# 买家先买 trial 再升 pro 时保留历史码），所以授权码挂在 Account 下面，不直接挂
# 在“用户”上。Account 也是计费与联系信息的归集点。
class Account < ApplicationRecord
  has_many :licenses, dependent: :destroy
  has_many :license_events, through: :licenses

  STATUSES = %w[active suspended archived].freeze

  enum :status, { active: "active", suspended: "suspended", archived: "archived" }, validate: true

  validates :name, presence: true, length: { maximum: 120 }
  validates :email, presence: true, format: { with: URI::MailTo::EMAIL_REGEXP }, uniqueness: { case_sensitive: false }
  validates :status, presence: true

  normalizes :email, with: ->(value) { value.to_s.strip.downcase }
  normalizes :name, with: ->(value) { value.to_s.strip }
  normalizes :company, with: ->(value) { value.to_s.strip.presence }

  scope :search, ->(term) {
    next all if term.blank?

    pattern = "%#{sanitize_sql_like(term.to_s.strip)}%"
    where("name LIKE :q OR email LIKE :q OR company LIKE :q", q: pattern)
  }
  scope :ordered, -> { order(created_at: :desc) }

  # 账号停机时，它名下所有授权码都跟着停 —— 令牌里没有账号状态，靠这里在
  # /v1/verify 时统一拦。
  def suspends_licenses?
    !active?
  end

  def active_license_count
    licenses.active.count
  end

  # 后台列表里显示"这账号有没有能用的东西"。
  def license_summary
    return "无授权" if licenses.empty?

    "#{licenses.active.count} 有效 / 共 #{licenses.size}"
  end
end
