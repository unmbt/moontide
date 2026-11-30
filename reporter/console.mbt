///|
fn ansi(color : Bool, code : String, text : String) -> String {
  if color {
    "\u001b[\{code}m\{text}\u001b[0m"
  } else {
    text
  }
}

///|
fn fmt_fixed2(v : Double) -> String {
  let scaled = @math.round(v * 100.0).to_int64()
  let neg = scaled < 0L
  let abs_s = if neg { -scaled } else { scaled }
  let whole = abs_s / 100L
  let frac = abs_s % 100L
  let prefix = if neg { "-" } else { "" }
  if frac < 10L {
    "\{prefix}\{whole}.0\{frac}"
  } else {
    "\{prefix}\{whole}.\{frac}"
  }
}

///|
fn fmt_latency_us(us : Int64) -> String {
  if us < 1_000L {
    "\{us}us"
  } else if us < 1_000_000L {
    "\{fmt_fixed2(us.to_double() / 1_000.0)}ms"
  } else {
    "\{fmt_fixed2(us.to_double() / 1_000_000.0)}s"
  }
}

///|
fn fmt_bytes(bytes : Int64) -> String {
  let b = bytes.to_double()
  if bytes < 1_024L {
    "\{bytes} B"
  } else if bytes < 1_048_576L {
    "\{fmt_fixed2(b / 1_024.0)} KiB"
  } else if bytes < 1_073_741_824L {
    "\{fmt_fixed2(b / 1_048_576.0)} MiB"
  } else {
    "\{fmt_fixed2(b / 1_073_741_824.0)} GiB"
  }
}

///|
/// Render human-readable console summary for `moontide test`.
pub fn render_test_console(
  report : TestReport,
  color~ : Bool = false,
) -> String {
  let buf = StringBuilder()
  for f in report.files {
    let badge = if f.passed {
      ansi(color, "32;1", "PASS")
    } else {
      ansi(color, "31;1", "FAIL")
    }
    buf.write_string("\{badge} \{f.file} (\{f.elapsed_ms}ms)\n")
    match f.error {
      Some(err_msg) =>
        buf.write_string("  \{ansi(color, "31", "error")}: \{err_msg}\n")
      None => ()
    }
    for entry in f.entries {
      if !entry.status_matched {
        buf.write_string(
          "  entry #\{entry.entry_index + 1}: \{ansi(color, "31", "HTTP status/version mismatch")}\n",
        )
      }
      for a in entry.asserts {
        if !a.passed {
          buf.write_string(
            "  \{a.span.file}:\{a.span.line}:\{a.span.column} \{ansi(color, "31", "assert failed")}: \{a.query_display}\n",
          )
          buf.write_string("    expected: \{a.expected_display}\n")
          buf.write_string("    actual:   \{a.actual_display}\n")
        }
      }
    }
  }
  buf.write_string("\nSummary: ")
  buf.write_string(
    "\{report.passed_files}/\{report.total_files} passed, \{report.failed_files} failed (\{report.elapsed_ms}ms)\n",
  )
  buf.to_string()
}

///|
/// Render human-readable console summary for `moontide bench`.
pub fn render_bench_console(
  report : BenchReport,
  color~ : Bool = false,
) -> String {
  let buf = StringBuilder()
  let s = report.summary
  let success_reqs = if s.total_requests >= s.total_errors {
    s.total_requests - s.total_errors
  } else {
    0L
  }
  let success_rate = if s.total_requests == 0L {
    0.0
  } else {
    success_reqs.to_double() * 100.0 / s.total_requests.to_double()
  }
  buf.write_string("\{ansi(color, "1;4", "Summary:")} (\{report.target})\n")
  let sr_color = if success_rate >= 100.0 {
    "32;1"
  } else if success_rate >= 99.0 {
    "33;1"
  } else {
    "31;1"
  }
  buf.write_string(
    "  Success rate:\t\{ansi(color, sr_color, "\{fmt_fixed2(success_rate)}%")}\n",
  )
  buf.write_string(
    "  Total:\t\{fmt_fixed2(s.elapsed_ms.to_double() / 1000.0)}s (\{s.total_requests} reqs, \{s.total_errors} errors)\n",
  )
  buf.write_string(
    "  Fastest:\t\{ansi(color, "32", fmt_latency_us(s.latency.min_us))}\n",
  )
  buf.write_string(
    "  Average:\t\{ansi(color, "36", fmt_latency_us(s.latency.mean_us.to_int64()))}\n",
  )
  buf.write_string(
    "  Slowest:\t\{ansi(color, "33", fmt_latency_us(s.latency.max_us))}\n",
  )
  buf.write_string("  Requests/sec:\t\{fmt_fixed2(s.rps)}\n")
  buf.write_string(
    "  Total data:\t\{fmt_bytes(s.total_bytes_received)} (\{fmt_bytes(s.throughput_bytes_per_sec.to_int64())}/s)\n",
  )
  buf.write_string("\n\{ansi(color, "1;4", "Latency distribution:")}\n")
  buf.write_string("  50.0% in \{fmt_latency_us(s.latency.p50_us)}\n")
  buf.write_string("  75.0% in \{fmt_latency_us(s.latency.p75_us)}\n")
  buf.write_string("  90.0% in \{fmt_latency_us(s.latency.p90_us)}\n")
  buf.write_string("  95.0% in \{fmt_latency_us(s.latency.p95_us)}\n")
  buf.write_string("  99.0% in \{fmt_latency_us(s.latency.p99_us)}\n")
  buf.write_string("  99.9% in \{fmt_latency_us(s.latency.p999_us)}\n")
  if !s.status_codes.is_empty() {
    buf.write_string("\n\{ansi(color, "1;4", "Status code distribution:")}\n")
    let codes : Array[Int32] = []
    s.status_codes.each((k, _) => codes.push(k))
    codes.sort()
    for code in codes {
      let cnt = s.status_codes.get(code).unwrap_or(0L)
      let c_code = if code >= 200 && code < 300 {
        "32"
      } else if code >= 400 && code < 500 {
        "33"
      } else if code >= 500 {
        "31"
      } else {
        "37"
      }
      buf.write_string(
        "  \{ansi(color, c_code, "[\{code}]")}\t\{cnt} responses\n",
      )
    }
  }
  if !s.error_counts.is_empty() {
    buf.write_string("\n\{ansi(color, "1;4", "Error distribution:")}\n")
    s.error_counts.each((cat, cnt) => {
      buf.write_string("  [\{cnt}]\t\{ansi(color, "31", cat)}\n")
    })
  }
  if !s.steps.is_empty() {
    buf.write_string("\n\{ansi(color, "1;4", "Step breakdown:")}\n")
    for st in s.steps {
      buf.write_string(
        "  #\{st.step_index + 1} \{st.step_name}: \{st.requests} reqs, \{st.errors} errs, \{fmt_fixed2(st.rps)} rps, p50=\{fmt_latency_us(st.latency.p50_us)}, p99=\{fmt_latency_us(st.latency.p99_us)}\n",
      )
    }
  }
  if !report.thresholds.is_empty() {
    buf.write_string("\n\{ansi(color, "1;4", "Thresholds:")}\n")
    for t in report.thresholds {
      let badge = if t.passed {
        ansi(color, "32;1", "PASS")
      } else {
        ansi(color, "31;1", "FAIL")
      }
      buf.write_string(
        "  \{badge} \{t.rule_display} (actual: \{t.actual_display}, expected: \{t.expected_display})\n",
      )
    }
  }
  buf.to_string()
}
