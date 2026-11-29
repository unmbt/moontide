# 示例：纯 .hurl 兼容健康检查脚本
# 运行：moontide test examples/healthcheck.hurl --var base_url=http://127.0.0.1:8080

GET {{base_url}}/healthz
Accept: application/json
HTTP 200
[Asserts]
header "Content-Type" contains "application/json"
jsonpath "$.status" == "ok"
duration < 100
