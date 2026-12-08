class LicensesController < ApplicationController
  before_action :set_license, only: %i[show edit update destroy revoke restore renew rotate_key]

  STATES = %w[active expired revoked suspended].freeze

  def index
    scope = filtered_scope
    @page = paginate(scope.includes(:account, :plan).order(created_at: :desc))
    @state_counts = state_counts
  end

  def show
    @events = @license.license_events.recent.limit(50)
    @activations = @license.activations.recent.limit(20)
    # 自检面板：这枚授权现在会签出什么令牌、能不能验过、到期时间对不对。
    @preview = LicenseToken.issue(@license)
    @self_verified = LicenseToken.verify(@preview.token).present?
    @plugin_verified = plugin_key_verifies?(@preview.token)
  end

  def new
    @license = License.new(account_id: params[:account_id], plan_id: Plan.active.ordered.first&.id)
    @license.expires_at = (@license.plan&.duration_days || 365).days.from_now
    @accounts = Account.active.order(:name)
  end

  def create
    @license = License.new(license_params)
    if @license.save
      # plain_key 只在这一次可读（库里只有摘要），所以用 flash 带到 show 页。
      flash[:plain_key] = @license.plain_key
      @license.log_event!("issued", actor: current_admin, note: "后台签发")
      redirect_to @license, notice: "授权已签发"
    else
      @accounts = Account.active.order(:name)
      render :new, status: :unprocessable_entity
    end
  end

  def edit
    @accounts = Account.active.order(:name)
  end

  def update
    if @license.update(license_params)
      redirect_to @license, notice: "授权已更新（下次复核生效）"
    else
      @accounts = Account.active.order(:name)
      render :edit, status: :unprocessable_entity
    end
  end

  def destroy
    account = @license.account
    @license.destroy!
    redirect_to account, notice: "授权已删除"
  end

  # ---------------------------------------------------------------- 动作

  def revoke
    @license.revoke!(reason: params[:reason].presence || "后台撤销", actor: current_admin)
    redirect_to @license, notice: "已撤销，插件下次复核会拿到 403"
  end

  def restore
    @license.restore!(expires_at: params[:expires_at].presence, actor: current_admin)
    redirect_to @license, notice: "已恢复"
  end

  def renew
    days = params[:days].presence&.to_i || @license.plan.duration_days
    @license.renew!(days: days, actor: current_admin)
    redirect_to @license, notice: "已续期 #{days} 天"
  end

  def rotate_key
    new_key = @license.rotate_key!(actor: current_admin)
    flash[:plain_key] = new_key
    redirect_to @license, notice: "已换发新码，旧码立即失效"
  end

  private

  def set_license
    @license = License.includes(:account, :plan).find(params[:id])
  end

  def filtered_scope
    scope = License.all

    case params[:state]
    when "active" then scope = License.active
    when "expired" then scope = scope.where(status: "active").where(expires_at: ..Time.current)
    when "revoked" then scope = scope.where(status: "revoked")
    when "suspended" then scope = scope.where(status: "suspended")
    end

    query = params[:q].to_s.strip
    if query.present?
      pattern = "%#{ActiveRecord::Base.sanitize_sql_like(query)}%"
      scope = scope.joins(:account)
                   .where("accounts.name LIKE :q OR accounts.email LIKE :q OR licenses.key_hint LIKE :q OR licenses.notes LIKE :q",
                          q: pattern)
    end

    scope
  end

  def state_counts
    now = Time.current
    base = License.all
    {
      "all" => base.count,
      "active" => base.where(status: "active").where(expires_at: now..).count,
      "expired" => base.where(status: "active").where(expires_at: ..now).count,
      "revoked" => base.where(status: "revoked").count,
      "suspended" => base.where(status: "suspended").count
    }
  end

  def license_params
    permitted = params.require(:license).permit(
      :account_id, :plan_id, :expires_at, :max_concurrent, :max_shots,
      :credits_remaining, :notes
    )

    # 功能位是三态：不覆盖（留空）、开、关。表单发的是 ""/"1"/"0"。
    overrides = params.dig(:license, :features_override) || {}
    cleaned = Plan::DEFAULT_FEATURES.each_with_object({}) do |key, out|
      value = overrides[key]
      next if value.blank?

      out[key] = ActiveModel::Type::Boolean.new.cast(value)
    end
    permitted[:features_override] = cleaned
    permitted
  end

  # 用插件内置的公钥验一遍 —— 和 signer:check 同款逻辑，放在详情页里随手能看。
  def plugin_key_verifies?(token)
    path = Rails.root.join("test/fixtures/files/plugin_public_key.pem")
    return nil unless path.exist?

    body, signature = token.split(".")
    key = OpenSSL::PKey.read(path.read)
    key.verify(nil, LicenseToken.decode_base64url(signature), body)
  rescue OpenSSL::PKey::PKeyError
    nil
  end
end
