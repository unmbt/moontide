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

///|
test "FR-010 mid: renders bench console, bench JSON schema v1, and JUnit XML" {
  let bench_rep : @reporter.BenchReport = {
    generated_at: "2026-11-30T00:00:00Z",
    target: "examples/checkout.tide",
    exit_code: 0,
    summary: {
      elapsed_ms: 1000L,
      total_requests: 500L,
      total_errors: 0L,
      total_bytes_received: 50_000L,
      rps: 500.0,
      throughput_bytes_per_sec: 50_000.0,
      status_codes: { 200: 500L },
      error_counts: Map([]),
      latency: {
        count: 500L,
        min_us: 100L,
        mean_us: 500.0,
        p50_us: 450L,
        p75_us: 600L,
        p90_us: 800L,
        p95_us: 900L,
        p99_us: 1200L,
        p999_us: 1500L,
        max_us: 2000L,
      },
      steps: [],
    },
    thresholds: [],
  }
  let console_out = @reporter.render_bench_console(bench_rep, color=false)
  assert_true(console_out.contains("Requests/sec:"))
  assert_true(console_out.contains("99.0% in"))
  let json_out = @reporter.render_bench_json(bench_rep)
  assert_true(json_out.stringify().contains("\"schemaVersion\":1"))
  let test_rep : @reporter.TestReport = {
    generated_at: "2026-11-30T00:00:00Z",
    exit_code: 2,
    total_files: 1,
    passed_files: 0,
    failed_files: 1,
    elapsed_ms: 12L,
    files: [
      {
        file: "a&b.tide",
        passed: false,
        elapsed_ms: 12L,
        entries: [],
        error: Some("expected <ok>"),
      },
    ],
  }
  let junit = @reporter.render_junit_xml(test_rep)
  assert_true(junit.contains("a&amp;b.tide"))
  assert_true(junit.contains("&lt;ok&gt;"))
}
