///|
fn transport_error_message(err : @transport.TransportError) -> String {
  match err {
    DnsFailed(host~, detail~) => "DNS lookup failed for \{host}: \{detail}"
    ConnectFailed(host~, detail~) => "connection failed to \{host}: \{detail}"
    TlsFailed(detail~) => "TLS error: \{detail}"
    Timeout(elapsed_ms~) => "request timed out after \{elapsed_ms}ms"
    ProtocolError(detail~) => "HTTP protocol error: \{detail}"
    Cancelled => "request cancelled"
    InvalidRequest(detail~) => "invalid request: \{detail}"
  }
}

///|
fn eval_error_message(err : @engine.EvalError) -> String {
  match err {
    UnboundVariable(name~) => "unbound variable '\{name}'"
    UnknownFunction(name~) => "unknown template function '\{name}'"
    InvalidFunctionArgs(name~, detail~) =>
      "invalid arguments for '\{name}': \{detail}"
    InvalidJsonPath(path~, detail~) => "invalid jsonpath '\{path}': \{detail}"
    CaptureNotFound(name~, detail~) => "capture '\{name}' failed: \{detail}"
    InvalidBodyEncoding(detail~) => "invalid body encoding: \{detail}"
  }
}

///|
fn make_eval_context(
  variables : Map[String, @engine.Value],
) -> @engine.EvalContext {
  let ctx = @engine.EvalContext::new()
  variables.each((k, v) => ctx.vars[k] = v)
  ctx
}

///|
#cfg(not(target="wasm-gc"))
async fn sleep_ms(ms : Int32) -> Unit noraise {
  @async.sleep(ms)
}

///|
#cfg(target="wasm-gc")
async fn sleep_ms(ms : Int32) -> Unit noraise {
  @async.sleep(ms) catch {
    _ => ()
  }
}

///|
/// Execute a parsed `TideDocument` sequentially against an injected async `Transport`.
pub async fn run_test_document(
  doc : @dsl.TideDocument,
  transport : &@transport.Transport,
  options : TestRunOptions,
) -> @reporter.FileTestReport noraise {
  let start_ms = (options.hooks.now_ms)()
  let ctx = make_eval_context(options.variables)
  let evaluations : Array[@engine.EntryEvaluation] = []
  let mut all_passed = true
  let mut file_error : String? = None
  for entry in doc.entries {
    // Optional pre-entry delay
    match entry.request.options.delay_ms {
      Some(d) if d > 0L => sleep_ms(d.to_int())
      _ => ()
    }
    let timeout_ms = entry.request.options.timeout_ms.unwrap_or(
      options.default_timeout_ms,
    )
    let follow_redirects = entry.request.options.location.unwrap_or(
      options.follow_redirects,
    )
    let insecure_tls = entry.request.options.insecure.unwrap_or(
      options.insecure_tls,
    )
    let max_retries = entry.request.options.retry.unwrap_or(
      options.default_retry,
    )
    let retry_interval_ms = entry.request.options.retry_interval_ms.unwrap_or(
      options.default_retry_interval_ms,
    )
    let mut attempt : Int32 = 0
    let mut entry_succeeded = false
    let mut last_eval : @engine.EntryEvaluation? = None
    let mut last_err : String? = None
    for ;; {
      let built_req = try
        @engine.build_http_request(entry.request, ctx, options.hooks)
      catch {
        e => {
          last_err = Some(eval_error_message(e))
          break
        }
      } noraise {
        r => r
      }
      let req : @transport.HttpRequest = {
        http_method: built_req.http_method,
        url: built_req.url,
        headers: built_req.headers,
        body: built_req.body,
        timeout_ms,
        follow_redirects,
        insecure_tls,
        protocol: built_req.protocol,
      }
      let resp_res : Result[@transport.HttpResponse, String] = Ok(
        transport.send(req),
      ) catch {
        e => Err(transport_error_message(e))
      }
      match resp_res {
        Ok(resp) => {
          let eval_res : Result[@engine.EntryEvaluation, String] = Ok(
            @engine.evaluate_entry(entry, resp, ctx, run_asserts=true),
          ) catch {
            e => Err(eval_error_message(e))
          }
          match eval_res {
            Ok(ev) => {
              last_eval = Some(ev)
              if ev.passed {
                entry_succeeded = true
                last_err = None
                break
              }
            }
            Err(msg) => last_err = Some(msg)
          }
        }
        Err(msg) => last_err = Some(msg)
      }
      if attempt >= max_retries {
        break
      }
      attempt = attempt + 1
      if retry_interval_ms > 0L {
        sleep_ms(retry_interval_ms.to_int())
      }
    }
    match last_eval {
      Some(ev) => evaluations.push(ev)
      None => ()
    }
    if !entry_succeeded {
      all_passed = false
      if last_err is Some(msg) {
        file_error = Some(msg)
      }
      break
    }
  }
  let end_ms = (options.hooks.now_ms)()
  let elapsed_ms = if end_ms >= start_ms { end_ms - start_ms } else { 0L }
  {
    file: doc.file,
    passed: all_passed,
    elapsed_ms,
    entries: evaluations,
    error: file_error,
  }
}

///|
/// Execute multiple `TideDocument` files with bounded parallelism (`jobs >= 1`).
/// Entries within each file always execute strictly sequentially; output order matches `docs`.
pub async fn run_test_documents(
  docs : Array[@dsl.TideDocument],
  transport : &@transport.Transport,
  options : TestRunOptions,
  jobs~ : Int32 = 1,
) -> Array[@reporter.FileTestReport] noraise {
  let n = docs.length()
  if n == 0 {
    return []
  }
  if jobs <= 1 || n == 1 {
    let out : Array[@reporter.FileTestReport] = []
    for doc in docs {
      let rep = run_test_document(doc, transport, options)
      out.push(rep)
      if !rep.passed && options.fail_fast {
        break
      }
    }
    return out
  }
  let worker_count = if jobs < n { jobs } else { n }
  let slots : Array[@reporter.FileTestReport?] = Array::make(n, None)
  let next_idx = Ref(0)
  let stopped = Ref(false)
  let res : Result[Unit, Error] = Ok(
    @async.with_task_group(group => {
      for _ in 0..<worker_count {
        group.spawn_bg(
          () => {
            for ;; {
              if stopped.val {
                break
              }
              let idx = next_idx.val
              if idx >= n {
                break
              }
              next_idx.val = idx + 1
              let rep = run_test_document(docs[idx], transport, options)
              slots[idx] = Some(rep)
              if !rep.passed && options.fail_fast {
                stopped.val = true
                break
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
  ignore(res)
  let out : Array[@reporter.FileTestReport] = []
  for slot in slots {
    match slot {
      Some(r) => out.push(r)
      None => ()
    }
  }
  out
}
