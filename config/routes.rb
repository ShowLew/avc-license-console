Rails.application.routes.draw do
  # ------------------------------------------------------------------ 插件 API
  # 契约固定，路径和字段对齐 ai-video-canvas 的 src/license.ts：
  #   POST /v1/verify   { key, product?, force? }
  #   GET  /v1/health
  # 新增的 /v1/public-key 只为了人工核对密钥，插件不会调用。
  #
  # `module: "api/v1"` 是必须的：不加就会去找顶层 `V1` 常量（路由里默认按
  # namespace 名做 constantize），而控制器实际在 Api::V1 下。
  namespace :v1, module: "api/v1", defaults: { format: :json } do
    post "verify" => "licenses#verify"
    get  "health" => "licenses#health"
    get  "public-key" => "licenses#public_key"
  end

  # ------------------------------------------------------------------ 登录
  get    "login" => "sessions#new", as: :login
  post   "login" => "sessions#create"
  delete "logout" => "sessions#destroy", as: :logout

  # ------------------------------------------------------------------ 后台
  get "dashboard" => "dashboard#show", as: :dashboard

  resources :accounts
  resources :plans, except: [:show]

  # 新建授权走 /licenses/new?account_id=…（账号详情页的「签发新授权」按钮）。
  # 不做嵌套路由：嵌套会多出一套 account_license_path，而授权本身自带 account_id，
  # 两套 URL 只会让视图里的 link_to 到处分裂。
  resources :licenses do
    member do
      post :revoke
      post :restore
      post :renew
      post :rotate_key
    end
  end

  resources :events, only: [:index]

  get "api-docs" => "pages#api_docs", as: :api_docs

  root "dashboard#show"
end
