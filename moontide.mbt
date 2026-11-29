///|
/// Public version string of the `unmbt/moontide` module.
pub let version : String = "0.1.0"

///|
/// Standard CLI exit codes defined in `docs/commands.md` and ADR-005.
#derive(Eq, Debug)
pub(all) enum ExitCode {
  Ok
  CliOrSyntaxError
  RuntimeOrAssertError
  ThresholdBreached
}

///|
/// Convert an `ExitCode` into its numeric OS exit status (`0`, `1`, `2`, `3`).
pub fn ExitCode::code(self : ExitCode) -> Int32 {
  match self {
    Ok => 0
    CliOrSyntaxError => 1
    RuntimeOrAssertError => 2
    ThresholdBreached => 3
  }
}

///|
/// Parse a `.tide` or `.hurl` document through the root facade.
pub fn parse_document(
  source : String,
  file? : String,
) -> @dsl.TideDocument raise @dsl.ParseError {
  @dsl.parse_document(source, file?)
}

///|
/// Run static checks on a parsed document through the root facade.
pub fn check_document(
  doc : @dsl.TideDocument,
  provided_vars~ : Array[String],
) -> Array[@dsl.Diagnostic] {
  @dsl.check_document(doc, provided_vars~)
}

///|
/// Evaluate benchmark thresholds through the root facade.
pub fn evaluate_thresholds(
  summary : @stats.BenchSummary,
  rules : Array[@dsl.ThresholdRule],
) -> Array[@stats.ThresholdEvaluation] {
  @stats.evaluate_thresholds(summary, rules)
}

///|
/// Execute a functional test document against an async `Transport` through the root facade.
pub async fn run_test_document(
  doc : @dsl.TideDocument,
  transport : &@transport.Transport,
  options : @runner.TestRunOptions,
) -> @reporter.FileTestReport noraise {
  @runner.run_test_document(doc, transport, options)
}

///|
/// Re-export `EvalContext::new` helper on the root facade.
pub fn new_eval_context() -> @engine.EvalContext {
  @engine.EvalContext::new()
}
