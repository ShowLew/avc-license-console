class DashboardController < ApplicationController
  def show
    now = Time.current

    @account_count = Account.count
    @active_license_count = License.active.count
    @expiring_count = License.active.where(expires_at: now..14.days.from_now).count
    @revoked_this_month = License.where(status: "revoked").where(revoked_at: now.beginning_of_month..).count
    @verifies_24h = LicenseEvent.where(kind: "verified", created_at: 24.hours.ago..).count

    @expiring = License.active.where(expires_at: now..14.days.from_now)
                       .includes(:account, :plan)
                       .order(:expires_at)
                       .limit(10)

    @recent_events = collapse_noisy(LicenseEvent.includes(license: [:account, :plan], actor: [])
                                                .recent
                                                .limit(60),
                                    limit: 12)
    @recent_licenses = License.includes(:account, :plan).ordered.limit(8)
  end

  private

  # 校验成功一次一条，6 小时一轮下来会把有意义的事件全冲掉。这里把**相邻**的
  # 同类高频事件折成一条（「校验通过 ×8」），而不是干脆不显示 —— 完全不显示的话，
  # 刚部署、只有校验记录的那几天，概览上会是一片空白，像坏了。
  def collapse_noisy(events, limit:)
    collapsed = []

    events.each do |event|
      last = collapsed.last
      if last && last[:event].noisy? && last[:event].kind == event.kind
        last[:count] += 1
        last[:last] = event
      else
        collapsed << { event: event, count: 1, last: event }
      end
      break if collapsed.size >= limit
    end

    collapsed
  end
end
