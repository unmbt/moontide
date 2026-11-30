///|
/// Active view tab inside the live `moontide bench` TUI dashboard (`Tab` cycles).
#derive(Eq, Debug)
pub(all) enum BenchViewTab {
  Overview
  Steps
  SlowSamples
}

///|
/// Normalized keyboard action from raw terminal input.
#derive(Eq, Debug)
pub(all) enum TuiAction {
  None
  AdjustUp
  AdjustDown
  NextTab
  TogglePause
  Quit
}

///|
/// Mutable UI state for the live `bench` terminal dashboard.
pub struct BenchTuiState {
  mut active_tab : BenchViewTab
  mut paused : Bool
  mut tick : Int32
  mut status_notice : String
  mut latest : @runner.LiveBenchSnapshot?
}

///|
/// Create initial TUI dashboard state.
pub fn BenchTuiState::new() -> BenchTuiState {
  {
    active_tab: Overview,
    paused: false,
    tick: 0,
    status_notice: "",
    latest: None,
  }
}

///|
/// Update the latest live snapshot shown in the dashboard.
pub fn BenchTuiState::set_snapshot(
  self : BenchTuiState,
  snap : @runner.LiveBenchSnapshot,
) -> Unit {
  self.latest = Some(snap)
}

///|
/// Switch the active dashboard tab explicitly.
pub fn BenchTuiState::set_tab(self : BenchTuiState, tab : BenchViewTab) -> Unit {
  self.active_tab = tab
}

///|
/// Cycle to the next view tab (`Overview -> Steps -> SlowSamples -> Overview`).
pub fn BenchViewTab::next(self : BenchViewTab) -> BenchViewTab {
  match self {
    Overview => Steps
    Steps => SlowSamples
    SlowSamples => Overview
  }
}

///|
/// Parse a raw key string returned by `@tui_io.read_key()` into a `TuiAction`.
pub fn parse_hotkey(raw_key : String) -> TuiAction {
  match raw_key {
    "+" | "=" => AdjustUp
    "-" | "_" => AdjustDown
    "\t" => NextTab
    "p" | "P" => TogglePause
    "q" | "Q" | "\u0003" => Quit // q, Q, or Ctrl+C
    _ => None
  }
}

///|
/// Apply a `TuiAction` to UI state and `BenchController`.
/// Returns `true` when graceful exit was requested.
pub fn BenchTuiState::apply_action(
  self : BenchTuiState,
  action : TuiAction,
  controller : @runner.BenchController,
) -> Bool {
  match action {
    None => false
    AdjustUp => {
      controller.adjust_up()
      self.status_notice = match controller.current_qps() {
        Some(q) => "Target rate -> \{q.to_int64()} QPS"
        None => "Concurrency -> \{controller.current_concurrency()}"
      }
      false
    }
    AdjustDown => {
      controller.adjust_down()
      self.status_notice = match controller.current_qps() {
        Some(q) => "Target rate -> \{q.to_int64()} QPS"
        None => "Concurrency -> \{controller.current_concurrency()}"
      }
      false
    }
    NextTab => {
      self.active_tab = self.active_tab.next()
      self.status_notice = match self.active_tab {
        Overview => "View: Overview"
        Steps => "View: Steps Breakdown"
        SlowSamples => "View: Slow Samples"
      }
      false
    }
    TogglePause => {
      self.paused = !self.paused
      self.status_notice = if self.paused {
        "Display paused (benchmark still running)"
      } else {
        "Display resumed"
      }
      false
    }
    Quit => {
      controller.request_stop()
      self.status_notice = "Stopping gracefully..."
      true
    }
  }
}
