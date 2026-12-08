# 套餐。
#
# 套餐只决定**默认值**：功能位、并发、镜头上限。具体一枚授权码可以逐项覆盖
# （`License#features_override` 等），因为「先卖标准版再单独放一个反解析」是真实
# 需求，而为此新造一个套餐只会让后台越来越像一个数据库客户端。
#
# 套餐表是**线上唯一真源**：插件不读这里，插件只认签名令牌；这里改了下次复核
# 时就会生效（宽限期内的旧令牌除外，那由插件本地判定）。
class Plan < ApplicationRecord
  has_many :licenses, dependent: :restrict_with_error

  DEFAULT_FEATURES = %w[storyboard assets generate timeline reverseParse routing].freeze

  # 和 `ai-video-canvas/scripts/issue-license.mjs` 里的 PLANS 对齐。
  SEEDS = {
    "trial" => {
      name: "试用",
      features: { "storyboard" => true, "assets" => true, "generate" => false,
                  "timeline" => false, "reverseParse" => false, "routing" => false },
      max_concurrent: 1, max_shots: 20, duration_days: 14, credits: 0
    },
    "standard" => {
      name: "标准",
      features: { "storyboard" => true, "assets" => true, "generate" => true,
                  "timeline" => true, "reverseParse" => false, "routing" => false },
      max_concurrent: 2, max_shots: 200, duration_days: 365, credits: 0
    },
    "pro" => {
      name: "专业",
      features: { "storyboard" => true, "assets" => true, "generate" => true,
                  "timeline" => true, "reverseParse" => true, "routing" => true },
      max_concurrent: 4, max_shots: 2_000, duration_days: 365, credits: 0
    }
  }.freeze

  validates :code, presence: true, uniqueness: true,
                   format: { with: /\A[a-z0-9][a-z0-9_-]*\z/, message: "只能是小写字母、数字、下划线或短横线" }
  validates :name, presence: true, length: { maximum: 80 }
  validates :max_concurrent, numericality: { only_integer: true, greater_than: 0 }
  validates :max_shots, numericality: { only_integer: true, greater_than: 0 }
  validates :duration_days, numericality: { only_integer: true, greater_than: 0 }

  normalizes :code, with: ->(value) { value.to_s.strip.downcase }
  normalizes :name, with: ->(value) { value.to_s.strip }

  store_features :features

  scope :active, -> { where(active: true) }
  scope :ordered, -> { order(:position, :code) }

  # 把功能位补全成六个键（缺的 false），拿来喂表单和令牌。
  def normalized_features
    features.to_h.stringify_keys.slice(*DEFAULT_FEATURES).transform_values { |value| ActiveModel::Type::Boolean.new.cast(value) == true }
      .then { |given| DEFAULT_FEATURES.index_with { |key| given.fetch(key, false) } }
  end

  def to_s
    name
  end
end
