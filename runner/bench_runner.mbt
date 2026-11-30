///|
fn transport_error_category(err : @transport.TransportError) -> String {
  match err {
    DnsFailed(..) => "dns_error"
    ConnectFailed(..) => "connect_failed"
    TlsFailed(..) => "tls_error"
    Timeout(..) => "timeout"
    ProtocolError(..) => "protocol_error"
    Cancelled => "cancelled"
    InvalidRequest(..) => "invalid_request"
  }
}

///|
fn inc_map_i32(m : Map[Int32, Int64], key : Int32) -> Unit {
  let prev = m.get(key).unwrap_or(0L)
  m[key] = prev + 1L
}

///|
fn inc_map_str(m : Map[String, Int64], key : String) -> Unit {
  let prev = m.get(key).unwrap_or(0L)
  m[key] = prev + 1L
}

///|
fn is_static_single_entry(doc : @dsl.TideDocument) -> Bool {
  if doc.entries.length() != 1 {
    return false
  }
  let entry = doc.entries[0]
  let req = entry.request
  if req.url.contains("{{") {
    return false
  }
  for h in req.headers {
    if h.value.contains("{{") {
      return false
    }
  }
  for q in req.query_params {
    if q.key.contains("{{") || q.value.contains("{{") {
      return false
    }
  }
  match req.body {
    Empty | Base64(_) | Hex(_) => ()
    Text(s) | Json(s) => if s.contains("{{") { return false }
    Form(kvs) =>
      for kv in kvs {
        if kv.key.contains("{{") || kv.value.contains("{{") {
          return false
        }
      }
    FileRef(_) | Multipart(_) => return false
  }
  match entry.response {
    Some(r) => r.captures.is_empty()
    None => true
  }
}

///|
fn clamp_record(hist : @stats.HdrHistogram, value_us : Int64) -> Unit {
  let clamped = if value_us < 0L {
    0L
  } else if value_us > 60_000_000L {
    60_000_000L
  } else {
    value_us
  }
  hist.record(clamped) catch {
    _ => ()
  }
}

///|
fn step_display_name(entry : @dsl.Entry) -> String {
  match entry.request.options.name {
    Some(n) if !n.is_empty() => n
    _ => "step-\{entry.index + 1}"
  }
}

///|
fn record_slow_sample(
  samples : Array[SlowRequestSample],
  sample : SlowRequestSample,
) -> Unit {
  let max_samples : Int32 = 12
  if samples.length() < max_samples {
    samples.push(sample)
  } else {
    let mut min_idx : Int32 = 0
    for i in 1..<samples.length() {
      if samples[i].latency_us < samples[min_idx].latency_us {
        min_idx = i
      }
    }
    if sample.latency_us > samples[min_idx].latency_us {
      samples[min_idx] = sample
    }
  }
}

///|
fn sorted_slow_samples(
  samples : Array[SlowRequestSample],
) -> Array[SlowRequestSample] {
  let copy : Array[SlowRequestSample] = []
  for s in samples {
    copy.push(s)
  }
  copy.sort_by((a, b) => b.latency_us.compare(a.latency_us))
  copy
}

///|
fn clone_map_i32(src : Map[Int32, Int64]) -> Map[Int32, Int64] {
  let out : Map[Int32, Int64] = Map([])
  src.each((k, v) => out[k] = v)
  out
}

///|
fn clone_map_str(src : Map[String, Int64]) -> Map[String, Int64] {
  let out : Map[String, Int64] = Map([])
  src.each((k, v) => out[k] = v)
  out
}

///|
fn next_poisson_interval_us(
  qps : Double,
  hooks : @engine.DynamicHooks,
) -> Double {
  let r = (hooks.next_u64)()
  // Uniform U in (0, 1] using top 53 bits
  let u = ((r >> 11).to_double() + 1.0) / 9007199254740993.0
  -@math.ln(u) * 1_000_000.0 / qps
}

///|
fn load_model_label(model : LoadModel, controller : BenchController) -> String {
  match model {
    ClosedConcurrency(_) => "closed (c=\{controller.current_concurrency()})"
    OpenConstantRate(..) => {
      let q = controller.current_qps().unwrap_or(1.0).to_int64()
      "open-const (\{q} QPS)"
    }
    OpenPoissonRate(..) => {
      let q = controller.current_qps().unwrap_or(1.0).to_int64()
      "open-poisson (\{q} QPS)"
    }
  }
}

///|
async fn run_bench_impl(
  doc : @dsl.TideDocument,
  transport : &@transport.Transport,
  options : BenchRunOptions,
  controller : BenchController,
  on_snapshot : ((LiveBenchSnapshot) -> Unit)?,
  snapshot_interval_ms : Int32,
) -> @reporter.BenchReport noraise {
  let is_open_loop = match options.load_model {
    OpenConstantRate(..) | OpenPoissonRate(..) => true
    ClosedConcurrency(_) => false
  }
  let is_poisson = match options.load_model {
    OpenPoissonRate(..) => true
    _ => false
  }
  let initial_vu_count : Int32 = match options.load_model {
    ClosedConcurrency(n) => if n > 0 { n } else { 1 }
    OpenConstantRate(..) | OpenPoissonRate(..) => 1
  }
  let duration_ms : Int64? = match
    (options.duration_ms, options.max_iterations) {
    (None, None) => Some(10_000L)
    (d, _) => d
  }
  let max_iterations = options.max_iterations
  let warmup_ms = if options.warmup_ms > 0L { options.warmup_ms } else { 0L }
  let global_hist = @stats.HdrHistogram::new(
    max_value_us=60_000_000L,
    sigfigs=3,
  ) catch {
    _ => abort("unreachable: valid default histogram config")
  }
  let num_steps = doc.entries.length()
  let step_hists : Array[@stats.HdrHistogram] = []
  let step_reqs : Array[Int64] = []
  let step_errs : Array[Int64] = []
  for _ in 0..<num_steps {
    let sh = @stats.HdrHistogram::new(max_value_us=60_000_000L, sigfigs=3) catch {
      _ => abort("unreachable: valid default histogram config")
    }
    step_hists.push(sh)
    step_reqs.push(0L)
    step_errs.push(0L)
  }
  let status_codes : Map[Int32, Int64] = Map([])
  let error_counts : Map[String, Int64] = Map([])
  let total_requests = Ref(0L)
  let total_errors = Ref(0L)
  let total_bytes = Ref(0L)
  let iterations_started = Ref(0L)
  let iterations_completed = Ref(0L)
  let slow_samples : Array[SlowRequestSample] = []
  let rps_history : Array[Double] = []
  let track_live = on_snapshot is Some(_)
  let start_clock = @bench.monotonic_clock_start()
  let start_wall_ms = (options.hooks.now_ms)()
  let warmup_end_us = warmup_ms * 1_000L
  let deadline_us : Int64? = match duration_ms {
    Some(ms) => Some((ms + warmup_ms) * 1_000L)
    None => None
  }
  // Pre-build static request for single-entry fast path (zero per-request template allocations!)
  let fast_static_req : @transport.HttpRequest? = if is_static_single_entry(doc) &&
    !options.assert_enabled {
    let ctx = make_eval_context(options.variables)
    Some(@engine.build_http_request(doc.entries[0].request, ctx, options.hooks)) catch {
      _ => None
    }
  } else {
    None
  }
  let static_entry_resp = if num_steps == 1 {
    doc.entries[0].response
  } else {
    None
  }
  let static_step_name = if num_steps == 1 {
    step_display_name(doc.entries[0])
  } else {
    "step-1"
  }
  fn build_step_metrics(elapsed_sec : Double) -> Array[@stats.StepMetrics] {
    let steps : Array[@stats.StepMetrics] = []
    if num_steps > 1 {
      for i in 0..<num_steps {
        let sr = step_reqs[i]
        let se = step_errs[i]
        let s_rps = if elapsed_sec > 0.0 {
          sr.to_double() / elapsed_sec
        } else {
          0.0
        }
        steps.push({
          step_index: i,
          step_name: step_display_name(doc.entries[i]),
          requests: sr,
          errors: se,
          rps: s_rps,
          latency: step_hists[i].summary(),
        })
      }
    }
    steps
  }
  fn emit_snapshot(
    cb : (LiveBenchSnapshot) -> Unit,
    last_reqs : Ref[Int64],
    last_snap_us : Ref[Int64],
    finished : Bool,
  ) -> Unit {
    let now_us = @bench.monotonic_clock_end(start_clock).to_int64()
    let in_warmup = now_us < warmup_end_us
    let eff_us = if now_us > warmup_end_us {
      now_us - warmup_end_us
    } else {
      0L
    }
    let elapsed_ms = eff_us / 1_000L
    let elapsed_sec = eff_us.to_double() / 1_000_000.0
    let avg_rps = if elapsed_sec > 0.0 {
      total_requests.val.to_double() / elapsed_sec
    } else {
      0.0
    }
    let delta_us = now_us - last_snap_us.val
    let delta_reqs = total_requests.val - last_reqs.val
    let cur_rps = if delta_us > 0L && !in_warmup {
      delta_reqs.to_double() / (delta_us.to_double() / 1_000_000.0)
    } else {
      0.0
    }
    last_reqs.val = total_requests.val
    last_snap_us.val = now_us
    if !in_warmup {
      rps_history.push(cur_rps)
      if rps_history.length() > 60 {
        ignore(rps_history.remove(0))
      }
    }
    let hist_copy : Array[Double] = []
    for v in rps_history {
      hist_copy.push(v)
    }
    cb({
      target: doc.file,
      elapsed_ms,
      duration_ms,
      max_iterations,
      completed_iterations: iterations_completed.val,
      in_warmup,
      warmup_ms,
      load_mode_label: load_model_label(options.load_model, controller),
      target_concurrency: controller.current_concurrency(),
      target_qps: controller.current_qps(),
      total_requests: total_requests.val,
      total_errors: total_errors.val,
      total_bytes: total_bytes.val,
      current_rps: cur_rps,
      avg_rps,
      rps_history: hist_copy,
      status_codes: clone_map_i32(status_codes),
      error_counts: clone_map_str(error_counts),
      latency: global_hist.summary(),
      histogram_buckets: global_hist.distribution_buckets(num_bins=8),
      steps: build_step_metrics(elapsed_sec),
      slow_samples: sorted_slow_samples(slow_samples),
      finished,
    })
  }
  // Execute a single iteration (either static fast path or full multi-step flow)
  async fn run_one_iteration(
    iter_id : Int64,
    scheduled_us_opt : Int64?,
  ) -> Unit noraise {
    match fast_static_req {
      Some(static_req) => {
        let req_t0 = @bench.monotonic_clock_start()
        let resp_res : Result[
          @transport.HttpResponse,
          @transport.TransportError,
        ] = Ok(transport.send(static_req)) catch { e => Err(e) }
        let measured_us = @bench.monotonic_clock_end(req_t0).to_int64()
        let done_us = @bench.monotonic_clock_end(start_clock).to_int64()
        let sample_time_us = match scheduled_us_opt {
          Some(s) => s
          None => done_us
        }
        if sample_time_us < warmup_end_us || done_us < warmup_end_us {
          return
        }
        total_requests.val = total_requests.val + 1L
        step_reqs[0] = step_reqs[0] + 1L
        iterations_completed.val = iterations_completed.val + 1L
        match resp_res {
          Ok(resp) => {
            let service_us = if resp.timing.total_us > 0L {
              resp.timing.total_us
            } else {
              measured_us
            }
            let lat_us = match scheduled_us_opt {
              Some(sched) => {
                let queued_total = done_us - sched
                if queued_total > service_us {
                  queued_total
                } else {
                  service_us
                }
              }
              None => service_us
            }
            clamp_record(global_hist, lat_us)
            clamp_record(step_hists[0], lat_us)
            total_bytes.val = total_bytes.val + resp.body.length().to_int64()
            inc_map_i32(status_codes, resp.status)
            let mut err_label : String? = None
            match static_entry_resp {
              Some(r_spec) => {
                let ok = match r_spec.status {
                  Any => true
                  Exact(c) => resp.status == c
                  Class(d) => resp.status / 100 == d
                }
                if !ok {
                  total_errors.val = total_errors.val + 1L
                  step_errs[0] = step_errs[0] + 1L
                  inc_map_str(error_counts, "status_mismatch")
                  err_label = Some("status_mismatch")
                }
              }
              None =>
                if resp.status >= 400 {
                  total_errors.val = total_errors.val + 1L
                  step_errs[0] = step_errs[0] + 1L
                  let cat = "http_\{resp.status}"
                  inc_map_str(error_counts, cat)
                  err_label = Some(cat)
                }
            }
            if track_live {
              record_slow_sample(slow_samples, {
                elapsed_ms: (done_us - warmup_end_us) / 1_000L,
                step_name: static_step_name,
                status: resp.status,
                latency_us: lat_us,
                error: err_label,
              })
            }
          }
          Err(err) => {
            let lat_us = match scheduled_us_opt {
              Some(sched) => {
                let queued_total = done_us - sched
                if queued_total > measured_us {
                  queued_total
                } else {
                  measured_us
                }
              }
              None => measured_us
            }
            clamp_record(global_hist, lat_us)
            clamp_record(step_hists[0], lat_us)
            total_errors.val = total_errors.val + 1L
            step_errs[0] = step_errs[0] + 1L
            let cat = transport_error_category(err)
            inc_map_str(error_counts, cat)
            if track_live {
              record_slow_sample(slow_samples, {
                elapsed_ms: (done_us - warmup_end_us) / 1_000L,
                step_name: static_step_name,
                status: 0,
                latency_us: lat_us,
                error: Some(cat),
              })
            }
          }
        }
      }
      None => {
        let ctx = make_eval_context(options.variables)
        @engine.set_csv_row(ctx, iter_id)
        for step_idx, entry in doc.entries {
          if controller.is_stopped() {
            break
          }
          match deadline_us {
            Some(lim) => {
              let cur_us = @bench.monotonic_clock_end(start_clock).to_int64()
              if cur_us >= lim {
                break
              }
            }
            None => ()
          }
          let req_res : Result[@transport.HttpRequest, @engine.EvalError] = Ok(
            @engine.build_http_request(entry.request, ctx, options.hooks),
          ) catch {
            e => Err(e)
          }
          let req = match req_res {
            Ok(r) => r
            Err(_) => {
              let done_us = @bench.monotonic_clock_end(start_clock).to_int64()
              if done_us >= warmup_end_us {
                total_requests.val = total_requests.val + 1L
                total_errors.val = total_errors.val + 1L
                step_reqs[step_idx] = step_reqs[step_idx] + 1L
                step_errs[step_idx] = step_errs[step_idx] + 1L
                inc_map_str(error_counts, "template_error")
              }
              break
            }
          }
          let req_t0 = @bench.monotonic_clock_start()
          let resp_res : Result[
            @transport.HttpResponse,
            @transport.TransportError,
          ] = Ok(transport.send(req)) catch { e => Err(e) }
          let measured_us = @bench.monotonic_clock_end(req_t0).to_int64()
          let done_us = @bench.monotonic_clock_end(start_clock).to_int64()
          let sample_time_us = match scheduled_us_opt {
            Some(s) if step_idx == 0 => s
            _ => done_us
          }
          let record_sample = sample_time_us >= warmup_end_us &&
            done_us >= warmup_end_us
          match resp_res {
            Ok(resp) => {
              let service_us = if resp.timing.total_us > 0L {
                resp.timing.total_us
              } else {
                measured_us
              }
              let lat_us = match scheduled_us_opt {
                Some(sched) if step_idx == 0 => {
                  let queued_total = done_us - sched
                  if queued_total > service_us {
                    queued_total
                  } else {
                    service_us
                  }
                }
                _ => service_us
              }
              if record_sample {
                total_requests.val = total_requests.val + 1L
                step_reqs[step_idx] = step_reqs[step_idx] + 1L
                clamp_record(global_hist, lat_us)
                clamp_record(step_hists[step_idx], lat_us)
                total_bytes.val = total_bytes.val +
                  resp.body.length().to_int64()
                inc_map_i32(status_codes, resp.status)
              }
              let eval_res : Result[@engine.EntryEvaluation, @engine.EvalError] = Ok(
                @engine.evaluate_entry(
                  entry,
                  resp,
                  ctx,
                  run_asserts=options.assert_enabled,
                ),
              ) catch {
                e => Err(e)
              }
              match eval_res {
                Ok(ev) =>
                  if !ev.passed {
                    let err_cat = if !ev.status_matched {
                      "status_mismatch"
                    } else {
                      "assertion_failed"
                    }
                    if record_sample {
                      total_errors.val = total_errors.val + 1L
                      step_errs[step_idx] = step_errs[step_idx] + 1L
                      inc_map_str(error_counts, err_cat)
                      if track_live {
                        record_slow_sample(slow_samples, {
                          elapsed_ms: (done_us - warmup_end_us) / 1_000L,
                          step_name: step_display_name(entry),
                          status: resp.status,
                          latency_us: lat_us,
                          error: Some(err_cat),
                        })
                      }
                    }
                    break
                  } else if record_sample && track_live {
                    record_slow_sample(slow_samples, {
                      elapsed_ms: (done_us - warmup_end_us) / 1_000L,
                      step_name: step_display_name(entry),
                      status: resp.status,
                      latency_us: lat_us,
                      error: None,
                    })
                  }
                Err(_) => {
                  if record_sample {
                    total_errors.val = total_errors.val + 1L
                    step_errs[step_idx] = step_errs[step_idx] + 1L
                    inc_map_str(error_counts, "capture_failed")
                    if track_live {
                      record_slow_sample(slow_samples, {
                        elapsed_ms: (done_us - warmup_end_us) / 1_000L,
                        step_name: step_display_name(entry),
                        status: resp.status,
                        latency_us: lat_us,
                        error: Some("capture_failed"),
                      })
                    }
                  }
                  break
                }
              }
            }
            Err(err) => {
              let cat = transport_error_category(err)
              if record_sample {
                total_requests.val = total_requests.val + 1L
                total_errors.val = total_errors.val + 1L
                step_reqs[step_idx] = step_reqs[step_idx] + 1L
                step_errs[step_idx] = step_errs[step_idx] + 1L
                clamp_record(global_hist, measured_us)
                clamp_record(step_hists[step_idx], measured_us)
                inc_map_str(error_counts, cat)
                if track_live {
                  record_slow_sample(slow_samples, {
                    elapsed_ms: (done_us - warmup_end_us) / 1_000L,
                    step_name: step_display_name(entry),
                    status: 0,
                    latency_us: measured_us,
                    error: Some(cat),
                  })
                }
              }
              break
            }
          }
        }
        iterations_completed.val = iterations_completed.val + 1L
      }
    }
  }
  let work_done = Ref(false)
  let run_group_res : Result[Unit, Error] = Ok(
    @async.with_task_group(group => {
      // Optional live telemetry ticker coroutine (runs alongside load workers)
      match on_snapshot {
        Some(cb) => {
          let last_reqs = Ref(0L)
          let last_snap_us = Ref(0L)
          let tick_ms = if snapshot_interval_ms >= 20 {
            snapshot_interval_ms
          } else {
            50
          }
          group.spawn_bg(
            () => {
              for ;; {
                emit_snapshot(cb, last_reqs, last_snap_us, false)
                if work_done.val {
                  break
                }
                sleep_ms(tick_ms)
              }
              emit_snapshot(cb, last_reqs, last_snap_us, true)
            },
            allow_failure=true,
          )
        }
        None => ()
      }
      if is_open_loop {
        // Open-loop arrival-rate pacer (Constant or Poisson) — Coordinated Omission-free!
        group.spawn_bg(
          () => {
            let in_flight = Ref(0)
            let max_in_flight : Int32 = 1024
            let mut next_sched_us = 0.0
            let inner_res : Result[Unit, Error] = Ok(
              @async.with_task_group(dispatch_group => {
                for ;; {
                  if controller.is_stopped() {
                    break
                  }
                  let sched_us = next_sched_us.to_int64()
                  match deadline_us {
                    Some(lim) if sched_us >= lim => break
                    _ => ()
                  }
                  let iter_id = iterations_started.val
                  match max_iterations {
                    Some(max_it) if iter_id >= max_it => break
                    _ => ()
                  }
                  // Wait until intended arrival time (never shift schedule on server stall!)
                  let now_us = @bench.monotonic_clock_end(start_clock).to_int64()
                  if sched_us > now_us {
                    let wait_ms = ((sched_us - now_us) / 1_000L).to_int()
                    if wait_ms > 0 {
                      sleep_ms(wait_ms)
                    }
                    if controller.is_stopped() {
                      break
                    }
                  }
                  // Backpressure guard if in-flight cap is reached (preserves original sched_us!)
                  while in_flight.val >= max_in_flight &&
                        !controller.is_stopped() {
                    sleep_ms(1)
                  }
                  if controller.is_stopped() {
                    break
                  }
                  iterations_started.val = iter_id + 1L
                  let cur_qps = match controller.current_qps() {
                    Some(q) if q > 0.0 => q
                    _ => 1.0
                  }
                  let delta_us = if is_poisson {
                    next_poisson_interval_us(cur_qps, options.hooks)
                  } else {
                    1_000_000.0 / cur_qps
                  }
                  next_sched_us = next_sched_us + delta_us
                  in_flight.val = in_flight.val + 1
                  dispatch_group.spawn_bg(
                    () => {
                      run_one_iteration(iter_id, Some(sched_us))
                      in_flight.val = in_flight.val - 1
                    },
                    allow_failure=true,
                  )
                }
              }),
            ) catch {
              e => Err(e)
            }
            ignore(inner_res)
            work_done.val = true
          },
          allow_failure=true,
        )
      } else {
        // Closed-loop VU pool (supports fast path when non-live & dynamic +/- concurrency when live)
        let spawned_vus = Ref(0)
        group.spawn_bg(
          () => {
            let inner_res : Result[Unit, Error] = Ok(
              @async.with_task_group(vu_group => {
                fn spawn_vu(vu_id : Int32) -> Unit {
                  vu_group.spawn_bg(
                    () => {
                      match (fast_static_req, track_live) {
                        (Some(static_req), false) =>
                          // Zero-overhead hot path for single static URL non-live benchmarks
                          for ;; {
                            if controller.is_stopped() {
                              break
                            }
                            let now_us = @bench.monotonic_clock_end(start_clock).to_int64()
                            match deadline_us {
                              Some(lim) if now_us >= lim => break
                              _ => ()
                            }
                            match max_iterations {
                              Some(max_it) => {
                                if iterations_started.val >= max_it {
                                  break
                                }
                                iterations_started.val = iterations_started.val +
                                  1L
                              }
                              None => ()
                            }
                            let req_t0 = @bench.monotonic_clock_start()
                            let resp_res : Result[
                              @transport.HttpResponse,
                              @transport.TransportError,
                            ] = Ok(transport.send(static_req)) catch {
                              e => Err(e)
                            }
                            let measured_us = @bench.monotonic_clock_end(req_t0).to_int64()
                            let done_us = @bench.monotonic_clock_end(
                              start_clock,
                            ).to_int64()
                            if done_us < warmup_end_us {
                              continue
                            }
                            total_requests.val = total_requests.val + 1L
                            step_reqs[0] = step_reqs[0] + 1L
                            iterations_completed.val = iterations_completed.val +
                              1L
                            match resp_res {
                              Ok(resp) => {
                                let lat_us = if resp.timing.total_us > 0L {
                                  resp.timing.total_us
                                } else {
                                  measured_us
                                }
                                clamp_record(global_hist, lat_us)
                                clamp_record(step_hists[0], lat_us)
                                total_bytes.val = total_bytes.val +
                                  resp.body.length().to_int64()
                                inc_map_i32(status_codes, resp.status)
                                match static_entry_resp {
                                  Some(r_spec) => {
                                    let ok = match r_spec.status {
                                      Any => true
                                      Exact(c) => resp.status == c
                                      Class(d) => resp.status / 100 == d
                                    }
                                    if !ok {
                                      total_errors.val = total_errors.val + 1L
                                      step_errs[0] = step_errs[0] + 1L
                                      inc_map_str(
                                        error_counts, "status_mismatch",
                                      )
                                    }
                                  }
                                  None =>
                                    if resp.status >= 400 {
                                      total_errors.val = total_errors.val + 1L
                                      step_errs[0] = step_errs[0] + 1L
                                      inc_map_str(
                                        error_counts,
                                        "http_\{resp.status}",
                                      )
                                    }
                                }
                              }
                              Err(err) => {
                                clamp_record(global_hist, measured_us)
                                clamp_record(step_hists[0], measured_us)
                                total_errors.val = total_errors.val + 1L
                                step_errs[0] = step_errs[0] + 1L
                                inc_map_str(
                                  error_counts,
                                  transport_error_category(err),
                                )
                              }
                            }
                          }
                        _ =>
                          for ;; {
                            if controller.is_stopped() {
                              break
                            }
                            let now_us = @bench.monotonic_clock_end(start_clock).to_int64()
                            match deadline_us {
                              Some(lim) if now_us >= lim => break
                              _ => ()
                            }
                            if track_live &&
                              vu_id >= controller.current_concurrency() {
                              sleep_ms(25)
                              continue
                            }
                            let iter_id = iterations_started.val
                            match max_iterations {
                              Some(max_it) if iter_id >= max_it => break
                              _ => ()
                            }
                            iterations_started.val = iter_id + 1L
                            run_one_iteration(iter_id, None)
                          }
                      }
                    },
                    allow_failure=true,
                  )
                }
                for i in 0..<initial_vu_count {
                  spawn_vu(i)
                }
                spawned_vus.val = initial_vu_count
                if track_live {
                  // Supervisor loop to spawn extra VUs if user presses `+` in live TUI
                  vu_group.spawn_bg(
                    () => {
                      for ;; {
                        if controller.is_stopped() {
                          break
                        }
                        let now_us = @bench.monotonic_clock_end(start_clock).to_int64()
                        match deadline_us {
                          Some(lim) if now_us >= lim => break
                          _ => ()
                        }
                        match max_iterations {
                          Some(max_it) if iterations_started.val >= max_it =>
                            break
                          _ => ()
                        }
                        let desired = controller.current_concurrency()
                        while spawned_vus.val < desired {
                          let next_id = spawned_vus.val
                          spawned_vus.val = next_id + 1
                          spawn_vu(next_id)
                        }
                        sleep_ms(50)
                      }
                    },
                    allow_failure=true,
                  )
                }
              }),
            ) catch {
              e => Err(e)
            }
            ignore(inner_res)
            work_done.val = true
          },
          allow_failure=true,
        )
      }
    }),
  ) catch {
    e => Err(e)
  }
  ignore(run_group_res)
  let total_elapsed_us = @bench.monotonic_clock_end(start_clock).to_int64()
  let effective_us = if total_elapsed_us > warmup_end_us {
    total_elapsed_us - warmup_end_us
  } else {
    1_000L
  }
  let elapsed_ms = if effective_us >= 1_000L {
    effective_us / 1_000L
  } else {
    1L
  }
  let elapsed_sec = effective_us.to_double() / 1_000_000.0
  let rps = if elapsed_sec > 0.0 {
    total_requests.val.to_double() / elapsed_sec
  } else {
    0.0
  }
  let throughput = if elapsed_sec > 0.0 {
    total_bytes.val.to_double() / elapsed_sec
  } else {
    0.0
  }
  let steps = build_step_metrics(elapsed_sec)
  let summary : @stats.BenchSummary = {
    elapsed_ms,
    total_requests: total_requests.val,
    total_errors: total_errors.val,
    total_bytes_received: total_bytes.val,
    rps,
    throughput_bytes_per_sec: throughput,
    status_codes,
    error_counts,
    latency: global_hist.summary(),
    steps,
  }
  let thresholds = @stats.evaluate_thresholds(summary, options.thresholds)
  let mut any_threshold_failed = false
  for t in thresholds {
    if !t.passed {
      any_threshold_failed = true
      break
    }
  }
  let exit_code : Int32 = if total_requests.val == 0L ||
    (total_errors.val == total_requests.val && status_codes.is_empty()) {
    2
  } else if any_threshold_failed {
    3
  } else {
    0
  }
  {
    generated_at: start_wall_ms.to_string(),
    target: doc.file,
    exit_code,
    summary,
    thresholds,
  }
}

///|
/// Execute a benchmark scenario document against an injected async `Transport`.
pub async fn run_bench_document(
  doc : @dsl.TideDocument,
  transport : &@transport.Transport,
  options : BenchRunOptions,
) -> @reporter.BenchReport noraise {
  let controller = match options.load_model {
    ClosedConcurrency(n) => BenchController::new(n, None)
    OpenConstantRate(qps~) | OpenPoissonRate(qps~) =>
      BenchController::new(1, Some(qps))
  }
  run_bench_impl(doc, transport, options, controller, None, 100)
}

///|
/// Execute a benchmark with live periodic snapshots and interactive `BenchController` (`+`/`-`/`q`).
pub async fn run_bench_document_live(
  doc : @dsl.TideDocument,
  transport : &@transport.Transport,
  options : BenchRunOptions,
  controller : BenchController,
  on_snapshot : (LiveBenchSnapshot) -> Unit,
  snapshot_interval_ms~ : Int32 = 100,
) -> @reporter.BenchReport noraise {
  run_bench_impl(
    doc,
    transport,
    options,
    controller,
    Some(on_snapshot),
    snapshot_interval_ms,
  )
}
