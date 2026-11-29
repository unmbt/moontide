///|
test "FR-001 mid: parses multi-step checkout flow with captures, asserts, and bench" {
  let src =
    #|POST {{base_url}}/api/v1/login
    #|Content-Type: application/json
    #|{
    #|  "username": "{{user}}",
    #|  "password": "{{pass}}"
    #|}
    #|HTTP 200
    #|[Captures]
    #|token: jsonpath "$.data.token"
    #|[Asserts]
    #|jsonpath "$.code" == 0
    #|duration < 300
    #|
    #|POST {{base_url}}/api/v1/orders
    #|Authorization: Bearer {{token}}
    #|HTTP 201
    #|
    #|[Bench]
    #|concurrency: 50
    #|duration: 30s
    #|thresholds:
    #|  p99 < 250ms
    #|  error_rate < 0.1%
  let doc = @dsl.parse_document(src, file="checkout.tide")
  assert_eq(doc.entries.length(), 2)
  assert_true(doc.bench is Some(_))
}

///|
test "FR-004 mid: check_document flags unbound variable references" {
  let src =
    #|GET {{missing_host}}/ping
    #|HTTP 200
  let doc = @dsl.parse_document(src, file="missing.tide")
  let diags = @dsl.check_document(doc, provided_vars=[])
  assert_true(diags.length() > 0)
}
