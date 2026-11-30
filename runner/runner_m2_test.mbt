///|
#cfg(not(target="wasm-gc"))
async fn test_sleep_ms(ms : Int32) -> Unit noraise {
  @async.sleep(ms)
}

///|
#cfg(target="wasm-gc")
async fn test_sleep_ms(ms : Int32) -> Unit noraise {
  @async.sleep(ms) catch {
    _ => ()
  }
}

///|
priv struct StalledQueueTransport {
  mut next_free_us : Int64
  start_clock : @bench.Timestamp
  stall_first_us : Int64
  service_us : Int64
  mut seen : Int32
}

///|
impl @transport.Transport for StalledQueueTransport with fn send(self, _req) {
  let req_idx = self.seen
  self.seen = self.seen + 1
  let now_us = @bench.monotonic_clock_end(self.start_clock).to_int64()
  let begin_us = if now_us > self.next_free_us {
    now_us
  } else {
    self.next_free_us
  }
  let dur_us = if req_idx == 1 { self.stall_first_us } else { self.service_us }
  let finish_us = begin_us + dur_us
  self.next_free_us = finish_us
  let wait_ms = ((finish_us - now_us) / 1_000L).to_int()
  if wait_ms > 0 {
    test_sleep_ms(wait_ms)
  }
  {
    protocol: @transport.HttpProtocol::Http11,
    status: 200,
    headers: [],
    body: b"ok",
    timing: {
      dns_us: 0L,
      tcp_connect_us: 0L,
      tls_handshake_us: 0L,
      ttfb_us: dur_us,
      body_transfer_us: 0L,
      total_us: dur_us,
    },
  }
}

///|
fn m2_simple_doc(name : String) -> @dsl.TideDocument {
  let span : @dsl.SourceSpan = {
    file: name,
    line: 1,
    column: 1,
    offset: 0,
    length: 1,
  }
  {
    file: name,
    entries: [
      {
        index: 0,
        request: {
          http_method: @dsl.HttpMethod::Get,
          url: "http://127.0.0.1:8080/ping",
          headers: [],
          query_params: [],
          body: @dsl.RequestBody::Empty,
          options: @dsl.EntryOptions::default(),
          span,
        },
        response: Some({
          version: @dsl.HttpVersionMatcher::Any,
          status: @dsl.StatusMatcher::Exact(200),
          captures: [],
          asserts: [],
          span,
        }),
        span,
      },
    ],
    bench: None,
  }
}

///|
fn m2_seeded_hooks() -> @engine.DynamicHooks {
  let seed = Ref(0x123456789ABCDEFUL)
  {
    now_ms: () => 1_700_000_000_000L,
    next_u64: () => {
      let mut x = seed.val
      x = x ^ (x >> 12)
      x = x ^ (x << 25)
      x = x ^ (x >> 27)
      seed.val = x
      x * 0x2545F4914F6CDD1DUL
    },
  }
}

///|
async test "FR-008 M2: open-loop --rate exposes queueing delay under server stall (Coordinated Omission)" {
  let doc = m2_simple_doc("co.tide")
  // Single server stalls 120ms on req #1, normal service time 5ms, open-loop arrival 50 QPS (every 20ms).
  let transport : StalledQueueTransport = {
    next_free_us: 0L,
    start_clock: @bench.monotonic_clock_start(),
    stall_first_us: 120_000L,
    service_us: 5_000L,
    seen: 0,
  }
  let opts : @runner.BenchRunOptions = {
    load_model: @runner.LoadModel::OpenConstantRate(qps=50.0),
    duration_ms: None,
    max_iterations: Some(8L),
    warmup_ms: 0L,
    workers: 1,
    assert_enabled: false,
    thresholds: [],
    variables: Map([]),
    hooks: m2_seeded_hooks(),
  }
  let rep = @runner.run_bench_document(doc, transport, opts)
  assert_eq(rep.exit_code, 0)
  assert_eq(rep.summary.total_requests, 8L)
  // Requests 2, 3, 4 arrive during the 120ms stall and MUST show queueing delay (> 40ms at p75!)
  assert_true(rep.summary.latency.p75_us > 40_000L)
  assert_true(rep.summary.latency.max_us >= 100_000L)
}

///|
async test "FR-008 M2: open-loop Poisson rate runs cleanly with exact iteration count" {
  let doc = m2_simple_doc("poisson.tide")
  let transport : StalledQueueTransport = {
    next_free_us: 0L,
    start_clock: @bench.monotonic_clock_start(),
    stall_first_us: 2_000L,
    service_us: 2_000L,
    seen: 0,
  }
  let opts : @runner.BenchRunOptions = {
    load_model: @runner.LoadModel::OpenPoissonRate(qps=200.0),
    duration_ms: None,
    max_iterations: Some(10L),
    warmup_ms: 0L,
    workers: 1,
    assert_enabled: false,
    thresholds: [],
    variables: Map([]),
    hooks: m2_seeded_hooks(),
  }
  let rep = @runner.run_bench_document(doc, transport, opts)
  assert_eq(rep.exit_code, 0)
  assert_eq(rep.summary.total_requests, 10L)
}

///|
priv struct WarmupSpikeTransport {
  start_clock : @bench.Timestamp
  warmup_cutoff_us : Int64
}

///|
impl @transport.Transport for WarmupSpikeTransport with fn send(self, _req) {
  let elapsed = @bench.monotonic_clock_end(self.start_clock).to_int64()
  let lat_us = if elapsed < self.warmup_cutoff_us {
    450_000L // Huge warmup spike that MUST be excluded
  } else {
    3_000L
  }
  test_sleep_ms(5)
  {
    protocol: @transport.HttpProtocol::Http11,
    status: 200,
    headers: [],
    body: b"ok",
    timing: {
      dns_us: 0L,
      tcp_connect_us: 0L,
      tls_handshake_us: 0L,
      ttfb_us: lat_us,
      body_transfer_us: 0L,
      total_us: lat_us,
    },
  }
}

///|
async test "FR-008 M2: warmup period excludes early spike samples from final HDR histogram" {
  let doc = m2_simple_doc("warmup.tide")
  let transport : WarmupSpikeTransport = {
    start_clock: @bench.monotonic_clock_start(),
    warmup_cutoff_us: 40_000L,
  }
  let opts : @runner.BenchRunOptions = {
    load_model: @runner.LoadModel::ClosedConcurrency(2),
    duration_ms: Some(100L),
    max_iterations: None,
    warmup_ms: 60L,
    workers: 1,
    assert_enabled: false,
    thresholds: [],
    variables: Map([]),
    hooks: m2_seeded_hooks(),
  }
  let rep = @runner.run_bench_document(doc, transport, opts)
  assert_eq(rep.exit_code, 0)
  assert_true(rep.summary.total_requests > 0L)
  // The 450ms warmup spike MUST NOT leak into final max_us!
  assert_true(rep.summary.latency.max_us < 100_000L)
}

///|
priv struct DelayedPassTransport {
  delay_ms : Int32
}

///|
impl @transport.Transport for DelayedPassTransport with fn send(self, _req) {
  if self.delay_ms > 0 {
    test_sleep_ms(self.delay_ms)
  }
  {
    protocol: @transport.HttpProtocol::Http11,
    status: 200,
    headers: [],
    body: b"ok",
    timing: @transport.TimingBreakdown::zero(),
  }
}

///|
async test "FR-005 M2: run_test_documents executes files in parallel (--jobs) preserving order" {
  let docs = [
    m2_simple_doc("a.tide"),
    m2_simple_doc("b.tide"),
    m2_simple_doc("c.tide"),
    m2_simple_doc("d.tide"),
  ]
  let transport : DelayedPassTransport = { delay_ms: 20, }
  let opts : @runner.TestRunOptions = {
    variables: Map([]),
    fail_fast: false,
    default_timeout_ms: 5_000L,
    default_retry: 0,
    default_retry_interval_ms: 0L,
    follow_redirects: false,
    insecure_tls: false,
    hooks: m2_seeded_hooks(),
  }
  let reports = @runner.run_test_documents(docs, transport, opts, jobs=4)
  assert_eq(reports.length(), 4)
  assert_eq(reports[0].file, "a.tide")
  assert_eq(reports[1].file, "b.tide")
  assert_eq(reports[2].file, "c.tide")
  assert_eq(reports[3].file, "d.tide")
  for r in reports {
    assert_true(r.passed)
  }
}

///|
async test "FR-012 M2: BenchController dynamic adjust_up/down and live graceful stop" {
  let ctrl_closed = @runner.BenchController::new(10, None)
  ctrl_closed.adjust_up()
  assert_eq(ctrl_closed.current_concurrency(), 11)
  ctrl_closed.adjust_down()
  assert_eq(ctrl_closed.current_concurrency(), 10)
  let ctrl_open = @runner.BenchController::new(1, Some(100.0))
  ctrl_open.adjust_up()
  assert_eq(ctrl_open.current_qps(), Some(110.0))
  ctrl_open.adjust_down()
  assert_eq(ctrl_open.current_qps(), Some(99.0))
  // Live snapshot + early graceful stop
  let doc = m2_simple_doc("live.tide")
  let transport : DelayedPassTransport = { delay_ms: 5, }
  let live_ctrl = @runner.BenchController::new(2, None)
  let snaps = Ref(0)
  let opts : @runner.BenchRunOptions = {
    load_model: @runner.LoadModel::ClosedConcurrency(2),
    duration_ms: Some(10_000L),
    max_iterations: None,
    warmup_ms: 0L,
    workers: 1,
    assert_enabled: false,
    thresholds: [],
    variables: Map([]),
    hooks: m2_seeded_hooks(),
  }
  let rep = @runner.run_bench_document_live(
    doc,
    transport,
    opts,
    live_ctrl,
    snap => {
      snaps.val = snaps.val + 1
      if snaps.val >= 2 || snap.total_requests >= 4L {
        live_ctrl.request_stop()
      }
    },
    snapshot_interval_ms=30,
  )
  assert_true(snaps.val >= 2)
  assert_true(rep.summary.total_requests > 0L)
  assert_true(rep.summary.elapsed_ms < 2_000L)
}
