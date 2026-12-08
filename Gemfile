source "https://rubygems.org"

ruby ">= 3.2.0"

gem "rails", "~> 7.2.1"

# 数据层：MySQL（服务器上已有 5.7）+ 原生的 mysql2 驱动。
gem "mysql2", "~> 0.5"

# Web：Puma + 轻量前端（服务端渲染 + 一份手写 CSS，不上打包器）。
gem "puma", ">= 5.0"
gem "sprockets-rails"

# 登录：bcrypt 只给 has_secure_password 用，不引入 Devise —— 这里只有一两个模型。
gem "bcrypt", "~> 3.1"

gem "bootsnap", require: false
gem "tzinfo-data", platforms: %i[windows jruby]

group :development, :test do
  gem "debug", platforms: %i[mri windows], require: "debug/prelude"
end

group :development do
  gem "web-console"
end
