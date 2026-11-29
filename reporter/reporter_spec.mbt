///|
/// Per-file functional test execution report.
#derive(Eq, Debug)
pub(all) struct FileTestReport {
  file : String
  passed : Bool
  elapsed_ms : Int64
  entries : Array[@engine.EntryEvaluation]
  error : String?
}

///|
/// Aggregate functional test suite report (`moontide test`).
#derive(Eq, Debug)
pub(all) struct TestReport {
  generated_at : String
  exit_code : Int32
  total_files : Int32
  passed_files : Int32
  failed_files : Int32
  elapsed_ms : Int64
  files : Array[FileTestReport]
}

///|
/// Aggregate load benchmark report (`moontide bench`).
#derive(Eq, Debug)
pub(all) struct BenchReport {
  generated_at : String
  target : String
  exit_code : Int32
  summary : @stats.BenchSummary
  thresholds : Array[@stats.ThresholdEvaluation]
}

///|
/// Render human-readable console summary for `moontide test`.
declare pub fn render_test_console(report : TestReport, color? : Bool) -> String

///|
/// Render schema-v1 JSON report for `moontide test --report-json`.
declare pub fn render_test_json(report : TestReport) -> Json

///|
/// Render JUnit XML report for CI test viewers (`--report-junit`).
declare pub fn render_junit_xml(report : TestReport) -> String

///|
/// Render human-readable console summary for `moontide bench`.
declare pub fn render_bench_console(
  report : BenchReport,
  color? : Bool,
) -> String

///|
/// Render schema-v1 JSON report for `moontide bench --report-json`.
declare pub fn render_bench_json(report : BenchReport) -> Json

///|
/// Redact sensitive HTTP header values (`Authorization`, `Cookie`, `Set-Cookie`, etc.).
declare pub fn redact_headers(
  headers : Array[(String, String)],
) -> Array[(String, String)]
