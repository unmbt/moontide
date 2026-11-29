///|
/// Errors raised by HDR Histogram or IPC statistics codec.
#derive(Eq, Debug)
pub(all) suberror StatsError {
  InvalidConfig(detail~ : String)
  OutOfRange(value_us~ : Int64, max_us~ : Int64)
  IncompatibleHistograms(detail~ : String)
  InvalidIpcFrame(detail~ : String)
}

///|
/// Opaque O(1)-memory High Dynamic Range Histogram (values in microseconds).
declare pub type HdrHistogram

///|
/// Create a new HDR Histogram (default `max_value_us = 60_000_000L`, `sigfigs = 3`).
declare pub fn HdrHistogram::new(
  max_value_us? : Int64,
  sigfigs? : Int32,
) -> HdrHistogram raise StatsError

///|
/// Record a single latency observation in microseconds.
declare pub fn HdrHistogram::record(
  self : HdrHistogram,
  value_us : Int64,
) -> Unit raise StatsError

///|
/// Losslessly merge another histogram with identical bucket geometry into `self`.
declare pub fn HdrHistogram::merge(
  self : HdrHistogram,
  other : HdrHistogram,
) -> Unit raise StatsError

///|
/// Total number of recorded samples.
declare pub fn HdrHistogram::count(self : HdrHistogram) -> Int64

///|
/// Query percentile latency in microseconds (`quantile` in `0.0..=100.0`).
declare pub fn HdrHistogram::percentile(
  self : HdrHistogram,
  quantile : Double,
) -> Int64

///|
/// Compute the standard percentile latency summary snapshot.
declare pub fn HdrHistogram::summary(self : HdrHistogram) -> LatencySummary

///|
/// Standardized latency summary (all durations in microseconds).
#derive(Eq, Debug)
pub(all) struct LatencySummary {
  count : Int64
  min_us : Int64
  mean_us : Double
  p50_us : Int64
  p75_us : Int64
  p90_us : Int64
  p95_us : Int64
  p99_us : Int64
  p999_us : Int64
  max_us : Int64
}

///|
/// Per-step benchmark metrics for multi-step `.tide` scenarios.
#derive(Eq, Debug)
pub(all) struct StepMetrics {
  step_index : Int32
  step_name : String
  requests : Int64
  errors : Int64
  rps : Double
  latency : LatencySummary
}

///|
/// Aggregate benchmark summary across global flow and individual steps.
#derive(Eq, Debug)
pub(all) struct BenchSummary {
  elapsed_ms : Int64
  total_requests : Int64
  total_errors : Int64
  total_bytes_received : Int64
  rps : Double
  throughput_bytes_per_sec : Double
  status_codes : Map[Int32, Int64]
  error_counts : Map[String, Int64]
  latency : LatencySummary
  steps : Array[StepMetrics]
}

///|
/// Evaluation result for a single `[Bench] thresholds` or `--threshold` rule.
#derive(Eq, Debug)
pub(all) struct ThresholdEvaluation {
  rule_display : String
  passed : Bool
  actual_display : String
  expected_display : String
}

///|
/// Evaluate CI performance gate thresholds against a `BenchSummary`.
declare pub fn evaluate_thresholds(
  summary : BenchSummary,
  rules : Array[@dsl.ThresholdRule],
) -> Array[ThresholdEvaluation]

///|
/// Incremental Master-Worker IPC statistics frame (emitted every ~200ms per worker).
#derive(Eq, Debug)
pub(all) struct WorkerDeltaFrame {
  worker_id : Int32
  seq : Int64
  delta_requests : Int64
  delta_errors : Int64
  delta_bytes : Int64
  status_deltas : Map[Int32, Int64]
  error_deltas : Map[String, Int64]
  histogram_payload : Bytes
}

///|
/// Encode a `WorkerDeltaFrame` for pipe transport between Worker and Master.
declare pub fn encode_delta_frame(frame : WorkerDeltaFrame) -> Bytes

///|
/// Decode a `WorkerDeltaFrame` received by the Master process.
declare pub fn decode_delta_frame(
  bytes : Bytes,
) -> WorkerDeltaFrame raise StatsError
