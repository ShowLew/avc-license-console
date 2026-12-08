class AccountsController < ApplicationController
  before_action :set_account, only: %i[show edit update]

  def index
    scope = Account.search(params[:q]).ordered
    scope = scope.where(status: params[:status]) if Account::STATUSES.include?(params[:status])
    @page = paginate(scope.includes(:licenses))
  end

  def show
    @licenses = @account.licenses.includes(:plan).ordered
    @events = LicenseEvent.where(license_id: @licenses.select(:id)).recent.limit(20)
  end

  def new
    @account = Account.new
  end

  def create
    @account = Account.new(account_params)
    if @account.save
      # 新客户直接带去签发第一枚授权 —— 建完客户下一步必然是给码。
      redirect_to new_license_path(account_id: @account.id), notice: "客户已创建，接下来签发授权"
    else
      render :new, status: :unprocessable_entity
    end
  end

  def edit; end

  def update
    if @account.update(account_params)
      redirect_to accounts_path, notice: "客户资料已更新"
    else
      render :edit, status: :unprocessable_entity
    end
  end

  private

  def set_account
    @account = Account.find(params[:id])
  end

  def account_params
    params.require(:account).permit(:name, :email, :company, :status, :note)
  end
end
