///|
fn threshold_op_str(op : @dsl.ThresholdOp) -> String {
  match op {
    Lt => "<"
    Lte => "<="
    Gt => ">"
    Gte => ">="
  }
}

///|
fn compare_op(
  actual : Double,
  op : @dsl.ThresholdOp,
  expected : Double,
) -> Bool {
  match op {
    Lt => actual < expected
    Lte => actual <= expected
    Gt => actual > expected
    Gte => actual >= expected
  }
}

///|
fn format_double_2(v : Double) -> String {
  let scaled = @math.round(v * 100.0).to_int64()
  let neg = scaled < 0L
  let abs_s = if neg { -scaled } else { scaled }
  let whole = abs_s / 100L
  let frac = abs_s % 100L
  let prefix = if neg { "-" } else { "" }
  if frac == 0L {
    "\{prefix}\{whole}"
  } else if frac < 10L {
    "\{prefix}\{whole}.0\{frac}"
  } else if frac % 10L == 0L {
    "\{prefix}\{whole}.\{frac / 10L}"
  } else {
    "\{prefix}\{whole}.\{frac}"
  }
}

///|
fn scale_latency_us(us : Double, unit : String) -> (Double, String) {
  match unit {
    "us" => (us, "\{format_double_2(us)}us")
    "s" => {
      let s = us / 1_000_000.0
      (s, "\{format_double_2(s)}s")
    }
    _ => {
      // default ms
      let ms = us / 1_000.0
      (ms, "\{format_double_2(ms)}ms")
    }
  }
}

///|
fn lookup_latency_metric(latency : LatencySummary, field : String) -> Double? {
  match field {
    "min" => Some(latency.min_us.to_double())
    "mean" => Some(latency.mean_us)
    "p50" => Some(latency.p50_us.to_double())
    "p75" => Some(latency.p75_us.to_double())
    "p90" => Some(latency.p90_us.to_double())
    "p95" => Some(latency.p95_us.to_double())
    "p99" => Some(latency.p99_us.to_double())
    "p99.9" | "p999" => Some(latency.p999_us.to_double())
    "max" => Some(latency.max_us.to_double())
    _ => None
  }
}

///|
fn resolve_metric(
  summary : BenchSummary,
  metric : String,
  unit : String,
) -> (Double, String)? {
  match lookup_latency_metric(summary.latency, metric) {
    Some(us) => Some(scale_latency_us(us, unit))
    None =>
      if metric == "rps" {
        Some((summary.rps, format_double_2(summary.rps)))
      } else if metric == "error_rate" {
        let rate = if summary.total_requests == 0L {
          0.0
        } else {
          summary.total_errors.to_double() / summary.total_requests.to_double()
        }
        if unit == "%" {
          let pct = rate * 100.0
          Some((pct, "\{format_double_2(pct)}%"))
        } else {
          Some((rate, format_double_2(rate)))
        }
      } else if metric.has_prefix("step.") {
        // Parse step.<index>.<field>
        let rest = metric[5:].to_owned()
        match rest.find(".") {
          Some(dot_pos) => {
            let idx_str = rest[:dot_pos].to_owned()
            let field = rest[dot_pos + 1:].to_owned()
            let parsed_idx : Int32? = Some(@string.parse_int(idx_str)) catch {
              _ => None
            }
            match parsed_idx {
              Some(idx) =>
                if idx >= 0 && idx < summary.steps.length() {
                  let step = summary.steps[idx]
                  match lookup_latency_metric(step.latency, field) {
                    Some(us) => Some(scale_latency_us(us, unit))
                    None =>
                      if field == "rps" {
                        Some((step.rps, format_double_2(step.rps)))
                      } else if field == "error_rate" {
                        let r = if step.requests == 0L {
                          0.0
                        } else {
                          step.errors.to_double() / step.requests.to_double()
                        }
                        if unit == "%" {
                          let pct = r * 100.0
                          Some((pct, "\{format_double_2(pct)}%"))
                        } else {
                          Some((r, format_double_2(r)))
                        }
                      } else {
                        None
                      }
                  }
                } else {
                  None
                }
              None => None
            }
          }
          None => None
        }
      } else {
        None
      }
  }
}

///|
/// Evaluate CI performance gate thresholds against a `BenchSummary`.
pub fn evaluate_thresholds(
  summary : BenchSummary,
  rules : Array[@dsl.ThresholdRule],
) -> Array[ThresholdEvaluation] {
  let out : Array[ThresholdEvaluation] = []
  for rule in rules {
    let op_s = threshold_op_str(rule.op)
    let expected_display = "\{format_double_2(rule.value)}\{rule.unit}"
    let rule_display = "\{rule.metric} \{op_s} \{expected_display}"
    match resolve_metric(summary, rule.metric, rule.unit) {
      Some((actual_val, actual_display)) => {
        let passed = compare_op(actual_val, rule.op, rule.value)
        out.push({
          rule_display,
          passed,
          actual_display,
          expected_display: "\{op_s} \{expected_display}",
        })
      }
      None =>
        out.push({
          rule_display,
          passed: false,
          actual_display: "<unknown metric>",
          expected_display: "\{op_s} \{expected_display}",
        })
    }
  }
  out
}
