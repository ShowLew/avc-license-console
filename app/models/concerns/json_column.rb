# 一处 JSON 列的读写封装。
#
# 功能位和事件元数据都是「一层 Hash」，但存法有两种：MySQL 的 json 列（驱动直接
# 给 Hash），以及 text 列里的一段 JSON 文本（老库 / SQLite 测试环境）。这个 concern
# 把两种都收成同一个口径：**读出来永远是 Hash，写进去接受 Hash / JSON 字符串 / 空**。
#
# 之所以值得单独写：`features_override` 一旦读成字符串，`features_override["generate"]`
# 就会静默变成 nil，于是所有功能位都变成了 false —— 一个不会报错的严重 bug。
module JsonColumn
  extend ActiveSupport::Concern

  class_methods do
    def store_json(column)
      # 注意：define_method 里必须显式写 `super(value)`，隐式 super 在这里会抛
      # "implicit argument passing of super from method defined by define_method()"。
      define_method(:"#{column}=") do |value|
        super(normalize_json_column_value(value))
      end

      define_method(column) do
        value = super()
        value.is_a?(String) ? parse_json_column_value(value) : (value || {})
      end
    end

    alias store_features store_json
  end

  private

  def normalize_json_column_value(value)
    case value
    when nil then nil
    when String then value.strip.empty? ? {} : value
    when Hash then value.to_h
    else value.respond_to?(:to_h) ? value.to_h : value
    end
  end

  def parse_json_column_value(value)
    parsed = JSON.parse(value)
    parsed.is_a?(Hash) ? parsed : {}
  rescue JSON::ParserError
    {}
  end
end
