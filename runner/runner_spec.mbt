///|
/// Load generation model for `moontide bench`.
#derive(Eq, Debug)
pub(all) enum LoadModel {
  ClosedConcurrency(Int32)
  OpenConstantRate(qps~ : Double)
  OpenPoissonRate(qps~ : Double)
}

///|
/// Options controlling a functional test run (`moontide test`).
pub(all) struct TestRunOptions {
  variables : Map[String, @engine.Value]
  fail_fast : Bool
  default_timeout_ms : Int64
  default_retry : Int32
  default_retry_interval_ms : Int64
  follow_redirects : Bool
  insecure_tls : Bool
  hooks : @engine.DynamicHooks
}

///|
/// Options controlling a benchmark run (`moontide bench`).
pub(all) struct BenchRunOptions {
  load_model : LoadModel
  duration_ms : Int64?
  max_iterations : Int64?
  warmup_ms : Int64
  workers : Int32
  assert_enabled : Bool
  thresholds : Array[@dsl.ThresholdRule]
  variables : Map[String, @engine.Value]
  hooks : @engine.DynamicHooks
}

///|
/// Execute a parsed `TideDocument` sequentially against an injected async `Transport`.
declare pub async fn run_test_document(
  doc : @dsl.TideDocument,
  transport : &@transport.Transport,
  options : TestRunOptions,
) -> @reporter.FileTestReport noraise

///|
/// Execute a benchmark scenario document against an injected async `Transport`.
declare pub async fn run_bench_document(
  doc : @dsl.TideDocument,
  transport : &@transport.Transport,
  options : BenchRunOptions,
) -> @reporter.BenchReport noraise
