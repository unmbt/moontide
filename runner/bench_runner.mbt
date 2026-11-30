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
    Empty => ()
    Text(s) | Json(s) => if s.contains("{{") { return false }
    Form(kvs) =>
      for kv in kvs {
        if kv.key.contains("{{") || kv.value.contains("{{") {
          return false
        }
      }
    FileRef(_) => return false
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
/// Execute a benchmark scenario document against an injected async `Transport`.
pub async fn run_bench_document(
  doc : @dsl.TideDocument,
  transport : &@transport.Transport,
  options : BenchRunOptions,
) -> @reporter.BenchReport noraise {
  let vu_count : Int32 = match options.load_model {
    ClosedConcurrency(n) => if n > 0 { n } else { 1 }
    OpenConstantRate(..) | OpenPoissonRate(..) => 16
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
  let run_group_res : Result[Unit, Error] = Ok(
    @async.with_task_group(group => {
      for _ in 0..<vu_count {
        group.spawn_bg(
          () => {
            match fast_static_req {
              Some(static_req) =>
                // Hot path: single static URL benchmark
                for ;; {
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
                      iterations_started.val = iterations_started.val + 1L
                    }
                    None => ()
                  }
                  let req_t0 = @bench.monotonic_clock_start()
                  let resp_res : Result[
                    @transport.HttpResponse,
                    @transport.TransportError,
                  ] = Ok(transport.send(static_req)) catch { e => Err(e) }
                  let measured_us = @bench.monotonic_clock_end(req_t0).to_int64()
                  let done_us = @bench.monotonic_clock_end(start_clock).to_int64()
                  if done_us < warmup_end_us {
                    continue
                  }
                  total_requests.val = total_requests.val + 1L
                  step_reqs[0] = step_reqs[0] + 1L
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
                      // Check expected status if specified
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
                          }
                        }
                        None =>
                          if resp.status >= 400 {
                            total_errors.val = total_errors.val + 1L
                            step_errs[0] = step_errs[0] + 1L
                            inc_map_str(error_counts, "http_\{resp.status}")
                          }
                      }
                    }
                    Err(err) => {
                      clamp_record(global_hist, measured_us)
                      clamp_record(step_hists[0], measured_us)
                      total_errors.val = total_errors.val + 1L
                      step_errs[0] = step_errs[0] + 1L
                      inc_map_str(error_counts, transport_error_category(err))
                    }
                  }
                }
              None =>
                // Multi-step or templated VU loop (isolated EvalContext per iteration)
                for ;; {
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
                      iterations_started.val = iterations_started.val + 1L
                    }
                    None => ()
                  }
                  let ctx = make_eval_context(options.variables)
                  for step_idx, entry in doc.entries {
                    match deadline_us {
                      Some(lim) => {
                        let cur_us = @bench.monotonic_clock_end(start_clock).to_int64()
                        if cur_us >= lim {
                          break
                        }
                      }
                      None => ()
                    }
                    let req_res : Result[
                      @transport.HttpRequest,
                      @engine.EvalError,
                    ] = Ok(
                      @engine.build_http_request(
                        entry.request,
                        ctx,
                        options.hooks,
                      ),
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
                    let record_sample = done_us >= warmup_end_us
                    match resp_res {
                      Ok(resp) => {
                        let lat_us = if resp.timing.total_us > 0L {
                          resp.timing.total_us
                        } else {
                          measured_us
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
                        let eval_res : Result[
                          @engine.EntryEvaluation,
                          @engine.EvalError,
                        ] = Ok(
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
                              if record_sample {
                                total_errors.val = total_errors.val + 1L
                                step_errs[step_idx] = step_errs[step_idx] + 1L
                                if !ev.status_matched {
                                  inc_map_str(error_counts, "status_mismatch")
                                } else {
                                  inc_map_str(error_counts, "assertion_failed")
                                }
                              }
                              break
                            }
                          Err(_) => {
                            if record_sample {
                              total_errors.val = total_errors.val + 1L
                              step_errs[step_idx] = step_errs[step_idx] + 1L
                              inc_map_str(error_counts, "capture_failed")
                            }
                            break
                          }
                        }
                      }
                      Err(err) => {
                        if record_sample {
                          total_requests.val = total_requests.val + 1L
                          total_errors.val = total_errors.val + 1L
                          step_reqs[step_idx] = step_reqs[step_idx] + 1L
                          step_errs[step_idx] = step_errs[step_idx] + 1L
                          clamp_record(global_hist, measured_us)
                          clamp_record(step_hists[step_idx], measured_us)
                          inc_map_str(
                            error_counts,
                            transport_error_category(err),
                          )
                        }
                        break
                      }
                    }
                  }
                }
            }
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
