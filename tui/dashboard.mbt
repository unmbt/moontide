///|
fn fmt_f1(v : Double) -> String {
  let scaled = (v * 10.0).round().to_int64()
  let neg = scaled < 0L
  let abs_v = if neg { -scaled } else { scaled }
  let whole = abs_v / 10L
  let frac = abs_v % 10L
  let sign = if neg { "-" } else { "" }
  "\{sign}\{whole}.\{frac}"
}

///|
fn fmt_f2(v : Double) -> String {
  let scaled = (v * 100.0).round().to_int64()
  let neg = scaled < 0L
  let abs_v = if neg { -scaled } else { scaled }
  let whole = abs_v / 100L
  let frac = abs_v % 100L
  let sign = if neg { "-" } else { "" }
  let frac_s = if frac < 10L { "0\{frac}" } else { "\{frac}" }
  "\{sign}\{whole}.\{frac_s}"
}

///|
fn fmt_latency_us(us : Int64) -> String {
  if us < 1_000L {
    "\{us}us"
  } else if us < 1_000_000L {
    "\{fmt_f2(us.to_double() / 1000.0)}ms"
  } else {
    "\{fmt_f2(us.to_double() / 1_000_000.0)}s"
  }
}

///|
fn fmt_bytes_rate(bps : Double) -> String {
  if bps >= 1_048_576.0 {
    "\{fmt_f2(bps / 1_048_576.0)} MB/s"
  } else if bps >= 1_024.0 {
    "\{fmt_f1(bps / 1_024.0)} KB/s"
  } else {
    "\{bps.to_int64()} B/s"
  }
}

///|
fn fmt_elapsed_ms(ms : Int64) -> String {
  if ms < 1_000L {
    "\{ms}ms"
  } else {
    "\{fmt_f1(ms.to_double() / 1000.0)}s"
  }
}

///|
fn compute_progress(snap : @runner.LiveBenchSnapshot) -> (Double, String) {
  if snap.in_warmup && snap.warmup_ms > 0L {
    return (0.0, "WARMUP (\{fmt_elapsed_ms(snap.warmup_ms)})")
  }
  match snap.duration_ms {
    Some(dur) if dur > 0L => {
      let raw = snap.elapsed_ms.to_double() / dur.to_double()
      let ratio = if raw > 1.0 { 1.0 } else if raw < 0.0 { 0.0 } else { raw }
      (ratio, "\{fmt_elapsed_ms(snap.elapsed_ms)} / \{fmt_elapsed_ms(dur)}")
    }
    _ =>
      match snap.max_iterations {
        Some(max_it) if max_it > 0L => {
          let raw = snap.completed_iterations.to_double() / max_it.to_double()
          let ratio = if raw > 1.0 {
            1.0
          } else if raw < 0.0 {
            0.0
          } else {
            raw
          }
          (ratio, "\{snap.completed_iterations} / \{max_it} iters")
        }
        _ => (0.0, "\{fmt_elapsed_ms(snap.elapsed_ms)} elapsed")
      }
  }
}

///|
fn status_color(code : Int32) -> String {
  if code >= 200 && code < 300 {
    "green"
  } else if code >= 300 && code < 400 {
    "cyan"
  } else if code >= 400 && code < 500 {
    "yellow"
  } else {
    "red"
  }
}

///|
fn build_overview_view(
  snap : @runner.LiveBenchSnapshot,
  width : Int32,
) -> @vnode.TuiNode {
  let inner_w = if width > 10 { width - 6 } else { 40 }
  let err_rate = if snap.total_requests > 0L {
    snap.total_errors.to_double() * 100.0 / snap.total_requests.to_double()
  } else {
    0.0
  }
  let elapsed_sec = if snap.elapsed_ms > 0L {
    snap.elapsed_ms.to_double() / 1000.0
  } else {
    1.0
  }
  let bps = snap.total_bytes.to_double() / elapsed_sec
  let raw_spark = if inner_w > 24 { inner_w - 18 } else { 20 }
  let spark_w = if raw_spark > 72 { 72 } else { raw_spark }
  let spark_data = if snap.rps_history.is_empty() {
    [0.0]
  } else {
    snap.rps_history
  }
  let kpi_row = @vnode.row(gap=2.0, [
    @components.stat("Live RPS", fmt_f1(snap.current_rps)),
    @components.stat("Avg RPS", fmt_f1(snap.avg_rps)),
    @components.stat("Requests", snap.total_requests.to_string()),
    @components.stat("Errors", "\{snap.total_errors} (\{fmt_f2(err_rate)}%)"),
    @components.stat("Throughput", fmt_bytes_rate(bps)),
  ])
  let spark_box = @vnode.column(
    border="rounded",
    border_color="cyan",
    padding_x=1.0,
    [
      kpi_row,
      @vnode.row(gap=1.0, [
        @vnode.text("RPS Trend:", fg="gray"),
        @components.sparkline(spark_data, width=spark_w, fg="green"),
      ]),
    ],
  )
  // Left panel: Latency Histogram + Percentiles
  let hist_lines : Array[@vnode.TuiNode] = [
    @vnode.text("Latency Histogram", fg="cyan", bold=true),
  ]
  if snap.histogram_buckets.is_empty() {
    hist_lines.push(@vnode.text("  (waiting for samples...)", fg="gray"))
  } else {
    let mut max_cnt = 1L
    for b in snap.histogram_buckets {
      if b.1 > max_cnt {
        max_cnt = b.1
      }
    }
    let bar_w = if width > 80 { 22 } else { 14 }
    for b in snap.histogram_buckets {
      let label = fmt_latency_us(b.0)
      let padded = if label.length() < 9 {
        " ".repeat(9 - label.length()) + label
      } else {
        label
      }
      let ratio = b.1.to_double() / max_cnt.to_double()
      let bar = @components.build_gauge(
        ratio,
        bar_w,
        style=@components.GaugeStyle::Blocks,
      )
      hist_lines.push(
        @vnode.row(height=1.0, [
          @vnode.text("\{padded} ", fg="gray"),
          @vnode.text(bar, fg="cyan"),
          @vnode.text(" \{b.1}", fg="white"),
        ]),
      )
    }
  }
  let lat = snap.latency
  let pct_cols = [
    @components.TableColumn::new("Metric", width=8),
    @components.TableColumn::new("Latency", width=10, align=Right),
    @components.TableColumn::new("Metric", width=8),
    @components.TableColumn::new("Latency", width=10, align=Right),
  ]
  let pct_rows = [
    ["Min", fmt_latency_us(lat.min_us), "P90", fmt_latency_us(lat.p90_us)],
    [
      "Mean",
      fmt_latency_us(lat.mean_us.to_int64()),
      "P95",
      fmt_latency_us(lat.p95_us),
    ],
    ["P50", fmt_latency_us(lat.p50_us), "P99", fmt_latency_us(lat.p99_us)],
    ["P75", fmt_latency_us(lat.p75_us), "P99.9", fmt_latency_us(lat.p999_us)],
    ["Max", fmt_latency_us(lat.max_us), "", ""],
  ]
  hist_lines.push(@components.divider(width=38))
  hist_lines.push(@components.table(pct_cols, pct_rows))
  let left_panel = @vnode.column(
    border="rounded",
    border_color="gray",
    padding_x=1.0,
    flex_grow=1.0,
    hist_lines,
  )
  // Right panel: Status Codes & Error Stream
  let right_lines : Array[@vnode.TuiNode] = [
    @vnode.text("Status Codes", fg="cyan", bold=true),
  ]
  let status_pairs : Array[(Int32, Int64)] = []
  snap.status_codes.each((k, v) => status_pairs.push((k, v)))
  status_pairs.sort_by((a, b) => a.0.compare(b.0))
  if status_pairs.is_empty() {
    right_lines.push(@vnode.text("  (none yet)", fg="gray"))
  } else {
    for p in status_pairs {
      let pct = if snap.total_requests > 0L {
        fmt_f1(p.1.to_double() * 100.0 / snap.total_requests.to_double())
      } else {
        "0.0"
      }
      right_lines.push(
        @vnode.row(height=1.0, [
          @vnode.text("[\{p.0}] ", fg=status_color(p.0), bold=true),
          @vnode.text("\{p.1} responses (\{pct}%)"),
        ]),
      )
    }
  }
  right_lines.push(@components.divider(width=30))
  right_lines.push(@vnode.text("Errors", fg="yellow", bold=true))
  let err_pairs : Array[(String, Int64)] = []
  snap.error_counts.each((k, v) => err_pairs.push((k, v)))
  err_pairs.sort_by((a, b) => b.1.compare(a.1))
  if err_pairs.is_empty() {
    right_lines.push(@vnode.text("  No errors", fg="green"))
  } else {
    let mut shown : Int32 = 0
    for ep in err_pairs {
      if shown >= 6 {
        break
      }
      right_lines.push(
        @vnode.row(height=1.0, [
          @vnode.text("[\{ep.1}] ", fg="red", bold=true),
          @vnode.text(ep.0),
        ]),
      )
      shown = shown + 1
    }
  }
  let right_panel = @vnode.column(
    border="rounded",
    border_color="gray",
    padding_x=1.0,
    flex_grow=1.0,
    right_lines,
  )
  @vnode.column(gap=0.0, [
    spark_box,
    @vnode.row(gap=1.0, [left_panel, right_panel]),
  ])
}

///|
fn build_steps_view(snap : @runner.LiveBenchSnapshot) -> @vnode.TuiNode {
  let cols = [
    @components.TableColumn::new("#", width=3, align=Right),
    @components.TableColumn::new("Step", width=18),
    @components.TableColumn::new("Reqs", width=8, align=Right),
    @components.TableColumn::new("Errs", width=6, align=Right),
    @components.TableColumn::new("RPS", width=8, align=Right),
    @components.TableColumn::new("P50", width=9, align=Right),
    @components.TableColumn::new("P95", width=9, align=Right),
    @components.TableColumn::new("P99", width=9, align=Right),
    @components.TableColumn::new("Max", width=9, align=Right),
  ]
  let rows : Array[Array[String]] = []
  if snap.steps.is_empty() {
    rows.push([
      "1",
      "request",
      snap.total_requests.to_string(),
      snap.total_errors.to_string(),
      fmt_f1(snap.avg_rps),
      fmt_latency_us(snap.latency.p50_us),
      fmt_latency_us(snap.latency.p95_us),
      fmt_latency_us(snap.latency.p99_us),
      fmt_latency_us(snap.latency.max_us),
    ])
  } else {
    for s in snap.steps {
      rows.push([
        (s.step_index + 1).to_string(),
        s.step_name,
        s.requests.to_string(),
        s.errors.to_string(),
        fmt_f1(s.rps),
        fmt_latency_us(s.latency.p50_us),
        fmt_latency_us(s.latency.p95_us),
        fmt_latency_us(s.latency.p99_us),
        fmt_latency_us(s.latency.max_us),
      ])
    }
  }
  @vnode.column(border="rounded", border_color="cyan", padding_x=1.0, [
    @vnode.text("Per-Step Breakdown", fg="cyan", bold=true),
    @components.table(cols, rows),
  ])
}

///|
fn build_slow_samples_view(snap : @runner.LiveBenchSnapshot) -> @vnode.TuiNode {
  let cols = [
    @components.TableColumn::new("Time", width=8, align=Right),
    @components.TableColumn::new("Step", width=16),
    @components.TableColumn::new("Status", width=7, align=Right),
    @components.TableColumn::new("Latency", width=11, align=Right),
    @components.TableColumn::new("Result", width=22),
  ]
  let rows : Array[Array[String]] = []
  for s in snap.slow_samples {
    let status_s = if s.status > 0 { s.status.to_string() } else { "-" }
    let res_s = match s.error {
      Some(e) => e
      None => "ok"
    }
    rows.push([
      "+\{fmt_elapsed_ms(s.elapsed_ms)}",
      s.step_name,
      status_s,
      fmt_latency_us(s.latency_us),
      res_s,
    ])
  }
  let children : Array[@vnode.TuiNode] = [
    @vnode.text("Slowest Sampled Requests (Top 12)", fg="yellow", bold=true),
  ]
  if rows.is_empty() {
    children.push(@vnode.text("  (no samples recorded yet)", fg="gray"))
  } else {
    children.push(@components.table(cols, rows))
  }
  @vnode.column(
    border="rounded",
    border_color="yellow",
    padding_x=1.0,
    children,
  )
}

///|
/// Build the complete `unmbt/tui` VNode tree for the live `bench` dashboard.
pub fn build_bench_dashboard(
  state : BenchTuiState,
  width : Int32,
  _height : Int32,
) -> @vnode.TuiNode {
  let tab_id = match state.active_tab {
    Overview => "overview"
    Steps => "steps"
    SlowSamples => "slow"
  }
  let tabs = @components.tab_bar(
    [
      ("1 Overview", "overview"),
      ("2 Steps", "steps"),
      ("3 Slow Samples", "slow"),
    ],
    tab_id,
  )
  let body_nodes : Array[@vnode.TuiNode] = []
  match state.latest {
    None => {
      body_nodes.push(
        @vnode.row(gap=2.0, [
          @components.spinner(state.tick, label="moontide bench"),
          @vnode.text("Initializing benchmark...", fg="gray"),
        ]),
      )
      body_nodes.push(tabs)
    }
    Some(snap) => {
      let badge = if state.paused {
        " [PAUSED]"
      } else if snap.in_warmup {
        " [WARMUP]"
      } else if snap.finished {
        " [DONE]"
      } else {
        ""
      }
      let badge_fg = if state.paused {
        "yellow"
      } else if snap.in_warmup {
        "magenta"
      } else {
        "green"
      }
      let header = @vnode.row(gap=2.0, [
        @components.spinner(state.tick, label="moontide bench"),
        @vnode.text(snap.target, fg="white", bold=true),
        @vnode.text("[\{snap.load_mode_label}]", fg="cyan"),
        @vnode.text(badge, fg=badge_fg, bold=true),
      ])
      let (prog_ratio, prog_label) = compute_progress(snap)
      let raw_bar = if width > 44 { width - 36 } else { 20 }
      let bar_w = if raw_bar > 60 { 60 } else { raw_bar }
      let progress_row = @vnode.row(gap=2.0, [
        @vnode.text("Progress:", fg="gray"),
        @components.progress_bar(prog_ratio, width=bar_w, show_percent=true),
        @vnode.text(prog_label, fg="white"),
      ])
      body_nodes.push(header)
      body_nodes.push(tabs)
      body_nodes.push(progress_row)
      let main_view = match state.active_tab {
        Overview => build_overview_view(snap, width)
        Steps => build_steps_view(snap)
        SlowSamples => build_slow_samples_view(snap)
      }
      body_nodes.push(main_view)
    }
  }
  let footer_parts : Array[@vnode.TuiNode] = [
    @vnode.text("[+/-] Load  [Tab] View  [p] Pause  [q] Stop", fg="gray"),
  ]
  if !state.status_notice.is_empty() {
    footer_parts.push(@vnode.text(" | \{state.status_notice}", fg="yellow"))
  }
  body_nodes.push(@vnode.row(footer_parts))
  @vnode.column(gap=0.0, body_nodes)
}

///|
/// Render a single frame of the bench TUI dashboard to an ANSI string (pure, testable).
pub fn render_bench_frame(
  state : BenchTuiState,
  width : Int32,
  height : Int32,
) -> String {
  let node = build_bench_dashboard(state, width, height)
  @vnode.render_vnode_once(width, height, node)
}
