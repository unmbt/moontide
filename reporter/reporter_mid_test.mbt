///|
test "SEC-001 mid: redacts sensitive authorization and cookie headers" {
  let headers = [
    ("Content-Type", "application/json"),
    ("Authorization", "Bearer super-secret-token"),
    ("Cookie", "JSESSIONID=abc123"),
  ]
  let redacted = @reporter.redact_headers(headers)
  assert_eq(redacted.length(), 3)
  assert_eq(redacted[0], ("Content-Type", "application/json"))
  assert_true(redacted[1].1 != "Bearer super-secret-token")
  assert_true(redacted[2].1 != "JSESSIONID=abc123")
}
