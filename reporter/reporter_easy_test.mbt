///|
test "FR-010 easy: renders console and JSON test report without I/O" {
  let report : @reporter.TestReport = {
    generated_at: "2026-11-29T12:00:00Z",
    exit_code: 0,
    total_files: 1,
    passed_files: 1,
    failed_files: 0,
    elapsed_ms: 42L,
    files: [
      {
        file: "examples/healthcheck.hurl",
        passed: true,
        elapsed_ms: 42L,
        entries: [],
        error: None,
      },
    ],
  }
  let text = @reporter.render_test_console(report, color=false)
  let json = @reporter.render_test_json(report)
  assert_true(text.length() > 0)
  ignore(json)
}
