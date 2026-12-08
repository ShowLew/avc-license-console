class PlansController < ApplicationController
  before_action :set_plan, only: %i[edit update destroy]

  def index
    @plans = Plan.ordered.includes(:licenses)
  end

  def new
    @plan = Plan.new(max_concurrent: 2, max_shots: 200, duration_days: 365,
                     features: Plan::DEFAULT_FEATURES.index_with { |key| %w[storyboard assets].include?(key) })
  end

  def create
    @plan = Plan.new(plan_params)
    if @plan.save
      redirect_to plans_path, notice: "套餐已创建"
    else
      render :new, status: :unprocessable_entity
    end
  end

  def edit; end

  def update
    if @plan.update(plan_params)
      redirect_to plans_path, notice: "套餐已更新（已发出的授权下次复核生效）"
    else
      render :edit, status: :unprocessable_entity
    end
  end

  def destroy
    if @plan.destroy
      redirect_to plans_path, notice: "套餐已删除"
    else
      # dependent: :restrict_with_error 会把原因写在 errors 上
      redirect_to plans_path, alert: @plan.errors.full_messages.to_sentence.presence || "套餐下面还有授权，不能删"
    end
  end

  private

  def set_plan
    @plan = Plan.find(params[:id])
  end

  def plan_params
    permitted = params.require(:plan).permit(:code, :name, :max_concurrent, :max_shots,
                                             :duration_days, :credits, :position, :active)
    features = params.dig(:plan, :features) || {}
    permitted[:features] = Plan::DEFAULT_FEATURES.each_with_object({}) do |key, out|
      out[key] = ActiveModel::Type::Boolean.new.cast(features[key]) == true
    end
    permitted
  end
end
