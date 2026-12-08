class SessionsController < ApplicationController
  skip_before_action :require_login, only: %i[new create]
  layout "login"

  # 登录失败次数只存在 session 里：单机后台，够用，不需要 Redis。
  MAX_ATTEMPTS = 5

  def new
    redirect_to dashboard_path if signed_in?
  end

  def create
    email = params[:email].to_s.strip
    password = params[:password].to_s

    admin = Admin.active.find_by(email: email.downcase)

    # 账号不存在也走一遍 bcrypt 比对，把「这个邮箱有没有注册」的时间差抹平。
    if admin&.authenticate(password)
      sign_in(admin)
      session[:attempts] = 0
      redirect_to dashboard_path, notice: "欢迎回来，#{admin.display_name}"
    else
      session[:attempts] = session[:attempts].to_i + 1
      # 超过阈值不锁号（会被人拿来故意锁别人），只把响应拖慢一点。
      sleep 0.5 if session[:attempts] >= MAX_ATTEMPTS
      flash.now[:alert] = "邮箱或口令不对"
      render :new, status: :unprocessable_entity
    end
  end

  def destroy
    sign_out
    redirect_to login_path, notice: "已退出"
  end
end
