# 后台基类。
#
# 三件事：登录校验、CSRF（后台表单必须有）、给视图用的 `current_admin`。
# 插件 API 的控制器**不继承这里** —— 见 Api::V1::LicensesController。
class ApplicationController < ActionController::Base
  before_action :require_login

  helper_method :current_admin, :signed_in?

  rescue_from ActiveRecord::RecordNotFound, with: :render_not_found

  private

  def current_admin
    return @current_admin if defined?(@current_admin)

    @current_admin = session[:admin_id] && Admin.active.find_by(id: session[:admin_id])
  end

  def signed_in?
    current_admin.present?
  end

  def require_login
    return if signed_in?

    respond_to do |format|
      format.html { redirect_to login_path, alert: "请先登录" }
      format.json { render json: { error: "unauthorized" }, status: :unauthorized }
    end
  end

  def sign_in(admin)
    reset_session
    session[:admin_id] = admin.id
    admin.update_column(:last_sign_in_at, Time.current)
    @current_admin = admin
  end

  def sign_out
    reset_session
    @current_admin = nil
  end

  def render_not_found
    flash.now[:alert] = "找不到这条记录"
    render plain: "找不到这条记录", status: :not_found
  end

  # 后台列表的简单分页：不引 kaminari，一页一页翻足够。
  # 返回 { records:, page:, pages:, total: }。
  def paginate(scope, per_page: 25)
    page = [params[:page].to_i, 1].max
    total = scope.count
    pages = [(total.to_f / per_page).ceil, 1].max
    records = scope.offset((page - 1) * per_page).limit(per_page)
    { records: records, page: page, pages: pages, total: total, per_page: per_page }
  end
end
