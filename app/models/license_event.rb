# 授权上的操作记录：签发、续期、撤销、换码、校验成功/失败、封禁……
#
# 这张表是**只追加**的：不更新、不删除（除非整枚授权被删）。出问题时它是唯一的
# 事实来源 —— 「这枚码是谁在什么时候停的」不该靠猜。
class LicenseEvent < ApplicationRecord
  belongs_to :license
  belongs_to :actor, class_name: "Admin", optional: true

  KINDS = %w[
    issued renewed revoked restored key_rotated plan_changed
    verified verify_failed suspended activated
  ].freeze

  store_json :metadata

  validates :kind, presence: true, inclusion: { in: KINDS }

  scope :recent, -> { order(created_at: :desc) }
  scope :since, ->(time) { where(created_at: time..) }

  def label
    {
      "issued" => "签发",
      "renewed" => "续期",
      "revoked" => "撤销",
      "restored" => "恢复",
      "key_rotated" => "换码",
      "plan_changed" => "改套餐",
      "verified" => "校验通过",
      "verify_failed" => "校验失败",
      "suspended" => "停机",
      "activated" => "激活"
    }.fetch(kind, kind)
  end

  # 校验类事件会刷得很频，列表里折起来显示。
  def noisy?
    %w[verified verify_failed activated].include?(kind)
  end
end
