///|
fn sample_snapshot() -> @runner.LiveBenchSnapshot {
  let sc : Map[Int32, Int64] = Map([])
  sc[200] = 480L
  sc[500] = 20L
  let ec : Map[String, Int64] = Map([])
  ec["http_500"] = 20L
  let lat : @stats.LatencySummary = {
    count: 500L,
    min_us: 1_200L,
    mean_us: 14_500.0,
    p50_us: 11_000L,
    p75_us: 18_000L,
    p90_us: 26_000L,
    p95_us: 34_000L,
    p99_us: 62_000L,
    p999_us: 95_000L,
    max_us: 110_000L,
  }
  {
    target: "examples/checkout.tide",
    elapsed_ms: 5_000L,
    duration_ms: Some(10_000L),
    max_iterations: None,
    completed_iterations: 250L,
    in_warmup: false,
    warmup_ms: 0L,
    load_mode_label: "open-const (100 QPS)",
    target_concurrency: 1,
    target_qps: Some(100.0),
    total_requests: 500L,
    total_errors: 20L,
    total_bytes: 256_000L,
    current_rps: 102.5,
    avg_rps: 100.0,
    rps_history: [90.0, 98.0, 100.0, 104.0, 102.5],
    status_codes: sc,
    error_counts: ec,
    latency: lat,
    histogram_buckets: [
      (15_000L, 260L),
      (30_000L, 150L),
      (60_000L, 70L),
      (110_000L, 20L),
    ],
    steps: [
      {
        step_index: 0,
        step_name: "login",
        requests: 250L,
        errors: 5L,
        rps: 50.0,
        latency: lat,
      },
      {
        step_index: 1,
        step_name: "create-order",
        requests: 250L,
        errors: 15L,
        rps: 50.0,
        latency: lat,
      },
    ],
    slow_samples: [
      {
        elapsed_ms: 4_200L,
        step_name: "create-order",
        status: 500,
        latency_us: 110_000L,
        error: Some("http_500"),
      },
    ],
    finished: false,
  }
}

///|
test "FR-012 M2: hotkey parsing and state transitions (+/-, Tab, p, q, Ctrl+C)" {
  assert_eq(@tui.parse_hotkey("+"), @tui.TuiAction::AdjustUp)
  assert_eq(@tui.parse_hotkey("="), @tui.TuiAction::AdjustUp)
  assert_eq(@tui.parse_hotkey("-"), @tui.TuiAction::AdjustDown)
  assert_eq(@tui.parse_hotkey("\t"), @tui.TuiAction::NextTab)
  assert_eq(@tui.parse_hotkey("p"), @tui.TuiAction::TogglePause)
  assert_eq(@tui.parse_hotkey("q"), @tui.TuiAction::Quit)
  assert_eq(@tui.parse_hotkey("\u0003"), @tui.TuiAction::Quit)
  assert_eq(@tui.parse_hotkey("x"), @tui.TuiAction::None)
  let ctrl = @runner.BenchController::new(1, Some(100.0))
  let st = @tui.BenchTuiState::new()
  assert_eq(st.active_tab, @tui.BenchViewTab::Overview)
  assert_false(st.apply_action(@tui.TuiAction::AdjustUp, ctrl))
  assert_eq(ctrl.current_qps(), Some(110.0))
  assert_false(st.apply_action(@tui.TuiAction::AdjustDown, ctrl))
  assert_eq(ctrl.current_qps(), Some(99.0))
  assert_false(st.apply_action(@tui.TuiAction::NextTab, ctrl))
  assert_eq(st.active_tab, @tui.BenchViewTab::Steps)
  assert_false(st.apply_action(@tui.TuiAction::NextTab, ctrl))
  assert_eq(st.active_tab, @tui.BenchViewTab::SlowSamples)
  assert_false(st.apply_action(@tui.TuiAction::NextTab, ctrl))
  assert_eq(st.active_tab, @tui.BenchViewTab::Overview)
  assert_false(st.apply_action(@tui.TuiAction::TogglePause, ctrl))
  assert_true(st.paused)
  assert_true(st.apply_action(@tui.TuiAction::Quit, ctrl))
  assert_true(ctrl.is_stopped())
}

///|
test "FR-012 M2: renders Overview, Steps, and SlowSamples views cleanly via unmbt/tui" {
  let st = @tui.BenchTuiState::new()
  st.set_snapshot(sample_snapshot())
  // Overview view (standard + wide terminal)
  let frame_overview = @tui.render_bench_frame(st, 100, 30)
  assert_true(frame_overview.contains("moontide bench"))
  assert_true(frame_overview.contains("1 Overview"))
  assert_true(frame_overview.contains("2 Steps"))
  assert_true(frame_overview.contains("3 Slow Samples"))
  assert_true(frame_overview.contains("checkout.tide"))
  assert_true(frame_overview.contains("Latency Histogram"))
  assert_true(frame_overview.contains("Status Codes"))
  assert_true(frame_overview.contains("[200]"))
  let frame_wide = @tui.render_bench_frame(st, 246, 36)
  assert_true(frame_wide.contains("1 Overview"))
  assert_true(frame_wide.contains("Status Codes"))
  // Steps view
  st.set_tab(@tui.BenchViewTab::Steps)
  let frame_steps = @tui.render_bench_frame(st, 100, 30)
  assert_true(frame_steps.contains("Per-Step Breakdown"))
  assert_true(frame_steps.contains("login"))
  assert_true(frame_steps.contains("create-order"))
  // SlowSamples view
  st.set_tab(@tui.BenchViewTab::SlowSamples)
  let frame_slow = @tui.render_bench_frame(st, 100, 30)
  assert_true(frame_slow.contains("Slowest Sampled Requests"))
  assert_true(frame_slow.contains("http_500"))
}
