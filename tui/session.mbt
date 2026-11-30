///|
/// Check whether stdin/console is attached to an interactive TTY.
pub fn is_interactive_tty() -> Bool {
  @tui_io.is_tty()
}

///|
/// Execute a benchmark with a live interactive `unmbt/tui` dashboard.
/// Automatically restores raw mode and exits alt-screen on completion or `q`/`Ctrl+C`.
pub async fn run_bench_with_tui(
  doc : @dsl.TideDocument,
  transport : &@transport.Transport,
  options : @runner.BenchRunOptions,
) -> @reporter.BenchReport noraise {
  let controller = match options.load_model {
    ClosedConcurrency(n) => @runner.BenchController::new(n, None)
    OpenConstantRate(qps~) | OpenPoissonRate(qps~) =>
      @runner.BenchController::new(1, Some(qps))
  }
  let state = BenchTuiState::new()
  let (init_cols, init_rows) = @tui_io.get_terminal_size()
  let cols = if init_cols >= 60 { init_cols } else { 80 }
  let rows = if init_rows >= 18 { init_rows } else { 24 }
  let app = @vnode.VNodeApp::new(cols, rows)
  @tui_io.enable_raw_mode()
  @tui_io.print_raw(@vnode.VNodeApp::init_terminal())
  defer {
    @tui_io.print_raw(@vnode.VNodeApp::restore_terminal())
    @tui_io.cleanup_stdin()
  }
  fn redraw() -> Unit {
    let (cw, ch) = @tui_io.get_terminal_size()
    let w = if cw >= 60 { cw } else { 80 }
    let h = if ch >= 18 { ch } else { 24 }
    if w != app.width || h != app.height {
      app.resize(w, h)
    }
    let node = build_bench_dashboard(state, w, h)
    let ansi = app.render_frame(node)
    if !ansi.is_empty() {
      @tui_io.print_raw(ansi)
    }
  }
  redraw()
  let bench_done = Ref(false)
  let report_slot : Ref[@reporter.BenchReport?] = Ref(None)
  let res : Result[Unit, Error] = Ok(
    @async.with_task_group(group => {
      // Non-blocking keyboard polling coroutine (handles +/-, Tab, p, q, Ctrl+C)
      group.spawn_bg(
        () => {
          while !bench_done.val {
            let key = @tui_io.read_key()
            if !key.is_empty() {
              let action = parse_hotkey(key)
              if action != TuiAction::None {
                let quit = state.apply_action(action, controller)
                redraw()
                if quit {
                  break
                }
              }
            }
            @async.sleep(25)
          }
        },
        allow_failure=true,
      )
      // Live benchmark runner coroutine
      let rep = @runner.run_bench_document_live(
        doc,
        transport,
        options,
        controller,
        snap => {
          state.tick = state.tick + 1
          if !state.paused || snap.finished {
            state.latest = Some(snap)
            redraw()
          }
        },
        snapshot_interval_ms=100,
      )
      report_slot.val = Some(rep)
      bench_done.val = true
    }),
  ) catch {
    e => Err(e)
  }
  ignore(res)
  match report_slot.val {
    Some(r) => r
    None =>
      @runner.run_bench_document(doc, transport, {
        load_model: options.load_model,
        duration_ms: Some(1L),
        max_iterations: Some(1L),
        warmup_ms: 0L,
        workers: 1,
        assert_enabled: options.assert_enabled,
        thresholds: options.thresholds,
        variables: options.variables,
        hooks: options.hooks,
      })
  }
}
