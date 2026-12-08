# 一台机器。
#
# 插件不发机器指纹（那是隐私，而且容易做得很糟），所以「激活」在这里的语义很轻：
# 记录「这枚码被多少个不同来源 IP 用过、各自最后什么时候来」，出问题时用来判断
# 是不是被一串人共享了。它**不参与**授权判定 —— 判定只看状态和到期时间。
#
# 因此没有唯一性与上限：把共享变成「拒绝服务」的代价比收益大得多。
class LicenseActivation < ApplicationRecord
  belongs_to :license

  validates :fingerprint, presence: true, uniqueness: { scope: :license_id }

  scope :recent, -> { order(last_seen_at: :desc) }

  # 指纹优先用显式的机器码；没有就拿 IP 兜底（插件不带机器码）。
  def self.fingerprint_for(request)
    explicit = request.headers["X-Machine-Id"].to_s.strip
    return Digest::SHA256.hexdigest(explicit) if explicit.present?

    Digest::SHA256.hexdigest(request.remote_ip.to_s)
  end

  def self.touch!(license, request)
    fingerprint = fingerprint_for(request)
    record = find_or_initialize_by(license: license, fingerprint: fingerprint)
    now = Time.current

    if record.new_record?
      record.assign_attributes(first_seen_at: now, last_seen_at: now, hits: 1, ip: request.remote_ip,
                               user_agent: request.user_agent.to_s.first(255))
      record.save!
      record
    else
      # 用 update_all 而不是 record.save：hits 是 SQL 自增，避免两个并发的
      # 校验请求互相覆盖计数（插件是后台定时复核，并发很常见）。
      self.where(id: record.id).update_all(
        ["last_seen_at = ?, hits = hits + 1, ip = ?, user_agent = ?, updated_at = ?",
         now, request.remote_ip, request.user_agent.to_s.first(255), now]
      )
      record
    end
  end
end
