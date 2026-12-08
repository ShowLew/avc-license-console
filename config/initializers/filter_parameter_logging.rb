# 日志里要抹掉的参数。
#
# `key` 是插件的授权码 —— 它出现在 /v1/verify 的请求体里，日志里留明文就等于
# 把授权码写进了日志轮转文件。
Rails.application.config.filter_parameters += %i[
  passw secret token _key crypt salt certificate otp ssn
  key authorization
]
