///|
/// Bounded slow-request sample captured for the live TUI slow-samples tab.
#derive(Eq, Debug)
pub(all) struct SlowRequestSample {
  elapsed_ms : Int64
  step_name : String
  status : Int32
  latency_us : Int64
  error : String?
}

///|
/// Real-time benchmark telemetry snapshot emitted periodically to the live TUI.
#derive(Eq, Debug)
pub(all) struct LiveBenchSnapshot {
  target : String
  elapsed_ms : Int64
  duration_ms : Int64?
  max_iterations : Int64?
  completed_iterations : Int64
  in_warmup : Bool
  warmup_ms : Int64
  load_mode_label : String
  target_concurrency : Int32
  target_qps : Double?
  total_requests : Int64
  total_errors : Int64
  total_bytes : Int64
  current_rps : Double
  avg_rps : Double
  rps_history : Array[Double]
  status_codes : Map[Int32, Int64]
  error_counts : Map[String, Int64]
  latency : @stats.LatencySummary
  histogram_buckets : Array[(Int64, Int64)]
  steps : Array[@stats.StepMetrics]
  slow_samples : Array[SlowRequestSample]
  finished : Bool
}

///|
/// Interactive control handle allowing the live TUI to dynamically adjust load (`+`/`-`)
/// or trigger graceful stop (`q`/`Ctrl+C`).
pub struct BenchController {
  priv mut stopped : Bool
  priv mut concurrency : Int32
  priv mut qps : Double?
}

///|
/// Create a new `BenchController` from initial concurrency and optional open-loop target QPS.
pub fn BenchController::new(
  initial_concurrency : Int32,
  initial_qps : Double?,
) -> BenchController {
  let c = if initial_concurrency > 0 { initial_concurrency } else { 1 }
  let q = match initial_qps {
    Some(v) if v > 0.0 => Some(v)
    _ => None
  }
  { stopped: false, concurrency: c, qps: q, }
}

///|
/// Request graceful benchmark stop (drains in-flight requests and emits final summary).
pub fn BenchController::request_stop(self : BenchController) -> Unit {
  self.stopped = true
}

///|
/// Return `true` if a graceful stop has been requested.
pub fn BenchController::is_stopped(self : BenchController) -> Bool {
  self.stopped
}

///|
/// Dynamically increase target QPS (open-loop) or concurrency (closed-loop) by ~10% (min +1).
pub fn BenchController::adjust_up(self : BenchController) -> Unit {
  match self.qps {
    Some(cur) => {
      let step = (cur * 0.1).round()
      let delta = if step < 1.0 { 1.0 } else { step }
      let next = cur + delta
      self.qps = Some(if next > 1_000_000.0 { 1_000_000.0 } else { next })
    }
    None => {
      let step = self.concurrency / 10
      let delta = if step < 1 { 1 } else { step }
      let next = self.concurrency + delta
      self.concurrency = if next > 4096 { 4096 } else { next }
    }
  }
}

///|
/// Dynamically decrease target QPS (open-loop) or concurrency (closed-loop) by ~10% (min 1).
pub fn BenchController::adjust_down(self : BenchController) -> Unit {
  match self.qps {
    Some(cur) => {
      let step = (cur * 0.1).round()
      let delta = if step < 1.0 { 1.0 } else { step }
      let next = cur - delta
      self.qps = Some(if next < 1.0 { 1.0 } else { next })
    }
    None => {
      let step = self.concurrency / 10
      let delta = if step < 1 { 1 } else { step }
      let next = self.concurrency - delta
      self.concurrency = if next < 1 { 1 } else { next }
    }
  }
}

///|
/// Current target concurrency (closed-loop mode).
pub fn BenchController::current_concurrency(self : BenchController) -> Int32 {
  self.concurrency
}

///|
/// Current target QPS (`Some(qps)` in open-loop mode, `None` in closed-loop mode).
pub fn BenchController::current_qps(self : BenchController) -> Double? {
  self.qps
}
