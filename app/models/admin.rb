# 后台管理员（运营 / 客服）。只做登录，不做多角色 —— 需要分级权限时再加。
class Admin < ApplicationRecord
  has_secure_password

  has_many :license_events, foreign_key: :actor_id, inverse_of: :actor, dependent: :nullify

  validates :email, presence: true, uniqueness: { case_sensitive: false },
                    format: { with: URI::MailTo::EMAIL_REGEXP }
  validates :password, length: { minimum: 8 }, if: -> { new_record? || password.present? }

  normalizes :email, with: ->(value) { value.to_s.strip.downcase }

  scope :active, -> { where(disabled_at: nil) }

  def disabled?
    disabled_at.present?
  end

  def display_name
    name.presence || email
  end
end
