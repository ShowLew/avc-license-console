module ApplicationHelper
  # 授权状态 → 徽章配色。未知状态一律灰，别让它冒充「有效」。
  def state_badge_class(state)
    case state
    when "active" then "ok"
    when "expired" then "warn"
    when "revoked", "suspended" then "danger"
    else "muted"
    end
  end

  # 时间：今天只显示时分，今年显示月日，更早显示年月日。
  def format_time(time, fallback: "—")
    return fallback if time.nil?

    now = Time.current
    if time.to_date == now.to_date
      time.strftime("%H:%M")
    elsif time.year == now.year
      time.strftime("%m-%d %H:%M")
    else
      time.strftime("%Y-%m-%d")
    end
  end

  def format_date(time, fallback: "—")
    time.nil? ? fallback : time.strftime("%Y-%m-%d")
  end

  # 「3 天后」「2 小时前」这种相对说法，列表里比时间戳好读。
  def distance_of_time(time)
    return "—" if time.nil?

    seconds = (Time.current - time).to_i
    return "刚刚" if seconds.abs < 60

    if seconds.positive?
      return "#{seconds / 60} 分钟前" if seconds < 3600
      return "#{seconds / 3600} 小时前" if seconds < 86_400

      "#{seconds / 86_400} 天前"
    else
      "#{-seconds / 86_400} 天后"
    end
  end

  # 剩余天数 → 语气（用于仪表盘和列表里的到期提示）。
  def expiry_tone(days)
    return "danger" if days <= 0
    return "warn" if days <= 7

    "muted"
  end

  def nav_link_class(*controllers)
    current = params[:controller]
    controllers.include?(current) ? "nav-item is-active" : "nav-item"
  end

  # 表单里的三态功能位："" = 跟随套餐，"1" = 强制开，"0" = 强制关。
  def feature_override_value(license, key)
    value = license.features_override.to_h.stringify_keys[key]
    value.nil? ? "" : (value ? "1" : "0")
  end

  def plan_feature_label(key)
    {
      "storyboard" => "拆分镜",
      "assets" => "资产库",
      "generate" => "并发生成",
      "timeline" => "时间轴",
      "reverseParse" => "反解析",
      "routing" => "多模型路由"
    }.fetch(key, key)
  end
end
