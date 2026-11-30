///|
/// JS Fetch-backed Transport using `moonbitlang/core/async/http` (Node.js 20+, Bun, Browser).
priv struct JsFetchTransport {
  unit : Unit
}

///|
fn JsFetchTransport::new() -> JsFetchTransport {
  { unit: (), }
}

///|
fn to_http_method(m : String) -> @http.RequestMethod {
  match m {
    "GET" => @http.RequestMethod::Get
    "HEAD" => @http.RequestMethod::Head
    "POST" => @http.RequestMethod::Post
    "PUT" => @http.RequestMethod::Put
    "DELETE" => @http.RequestMethod::Delete
    "CONNECT" => @http.RequestMethod::Connect
    "OPTIONS" => @http.RequestMethod::Options
    "TRACE" => @http.RequestMethod::Trace
    "PATCH" => @http.RequestMethod::Patch
    other => @http.RequestMethod::Extension(other)
  }
}

///|
impl @transport.Transport for JsFetchTransport with fn send(self, req) {
  ignore(self.unit)
  let t0 = @bench.monotonic_clock_start()
  let hdrs : Map[@http.CaseInsensitiveString, String] = Map([])
  for h in req.headers {
    let lower = h.0.to_lower()
    if lower == "host" ||
      lower == "content-length" ||
      lower == "transfer-encoding" {
      continue
    }
    hdrs[@http.CaseInsensitiveString(h.0)] = h.1
  }
  let res : Result[(@http.ResponseHeader, @http.MessageBody), Error] = Ok(
    @http.request_binary(
      to_http_method(req.http_method),
      req.url,
      req.body,
      headers=hdrs,
    ),
  ) catch {
    e => Err(e)
  }
  let total_us = @bench.monotonic_clock_end(t0).to_int64()
  match res {
    Ok((resp_hdr, msg_body)) => {
      let out_hdrs : Array[(String, String)] = []
      resp_hdr.headers.each((k, v) => out_hdrs.push((k.to_string(), v)))
      for c in resp_hdr.cookies {
        out_hdrs.push(("Set-Cookie", "\{c.name}=\{c.value}"))
      }
      {
        protocol: @transport.HttpProtocol::Http11,
        status: resp_hdr.code,
        headers: out_hdrs,
        body: msg_body.binary(),
        timing: {
          dns_us: 0L,
          tcp_connect_us: 0L,
          tls_handshake_us: 0L,
          ttfb_us: total_us,
          body_transfer_us: 0L,
          total_us,
        },
      }
    }
    Err(e) =>
      raise @transport.TransportError::ConnectFailed(
        host=req.url,
        detail="\{Repr(e)}",
      )
  }
}

///|
fn make_js_hooks() -> @engine.DynamicHooks {
  let seed = Ref(
    {
      let t = @env.now()
      if t == 0UL {
        0x9E3779B97F4A7C15UL
      } else {
        t
      }
    },
  )
  {
    now_ms: () => @env.now().reinterpret_as_int64(),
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
fn parse_vars_json(vars_json : String) -> Map[String, @engine.Value] {
  let out : Map[String, @engine.Value] = Map([])
  let parsed : Json? = Some(@json.parse(vars_json)) catch { _ => None }
  match parsed {
    Some(Object(map)) =>
      map.each((k, v) => {
        match v {
          String(s) => out[k] = @engine.Value::Str(s)
          Number(n, ..) => out[k] = @engine.Value::Float(n)
          True => out[k] = @engine.Value::Bool(true)
          False => out[k] = @engine.Value::Bool(false)
          _ => out[k] = @engine.Value::Str(v.stringify())
        }
      })
    _ => ()
  }
  out
}

///|
/// Return the moontide version string.
#export_name("version")
pub fn version() -> String {
  @lib.version
}

///|
/// Parse and statically check a `.tide`/`.hurl` source string (zero network I/O).
/// Returns JSON string `{ ok, exitCode, diagnostics }`.
#export_name("check_source_json")
pub fn check_source_json(
  source : String,
  file : String,
  vars_json : String,
) -> String {
  let vars = parse_vars_json(vars_json)
  let provided : Array[String] = []
  vars.each((k, _) => provided.push(k))
  let diags_arr : Array[Json] = []
  let mut has_error = false
  try @dsl.parse_document(source, file~) catch {
    e => {
      has_error = true
      let d : Map[String, Json] = Map([])
      d["message"] = Json::string("\{Repr(e)}")
      diags_arr.push(Json::object(d))
    }
  } noraise {
    doc => {
      let diags = @dsl.check_document(doc, provided_vars=provided)
      for d in diags {
        if d.severity == @dsl.DiagnosticSeverity::Error {
          has_error = true
        }
        let dobj : Map[String, Json] = Map([])
        dobj["file"] = Json::string(d.span.file)
        dobj["line"] = Json::number(d.span.line.to_double())
        dobj["column"] = Json::number(d.span.column.to_double())
        dobj["code"] = Json::string(d.code)
        dobj["message"] = Json::string(d.message)
        diags_arr.push(Json::object(dobj))
      }
    }
  }
  let root : Map[String, Json] = Map([])
  root["ok"] = Json::boolean(!has_error)
  root["exitCode"] = Json::number(if has_error { 1.0 } else { 0.0 })
  root["diagnostics"] = Json::array(diags_arr)
  Json::object(root).stringify()
}

///|
/// Parse and format a `.tide`/`.hurl` source string canonically.
/// Returns JSON string `{ ok, formatted?, error? }`.
#export_name("format_source_json")
pub fn format_source_json(source : String, file : String) -> String {
  let root : Map[String, Json] = Map([])
  try @dsl.parse_document(source, file~) catch {
    e => {
      root["ok"] = Json::boolean(false)
      root["error"] = Json::string("\{Repr(e)}")
    }
  } noraise {
    doc => {
      root["ok"] = Json::boolean(true)
      root["formatted"] = Json::string(@dsl.format_document(doc))
    }
  }
  Json::object(root).stringify()
}

///|
/// Execute a `.tide`/`.hurl` functional test asynchronously on Node.js / Bun / Browser via JS Promise.
#export_name("run_test_source_json")
pub fn run_test_source_json(
  source : String,
  file : String,
  vars_json : String,
) -> @js_async.Promise[String] {
  @js_async.Promise::from_async(() => {
    let vars = parse_vars_json(vars_json)
    let doc = @dsl.parse_document(source, file~) catch {
      e => {
        let err_obj : Map[String, Json] = Map([])
        err_obj["exitCode"] = Json::number(1.0)
        err_obj["error"] = Json::string("\{Repr(e)}")
        return Json::object(err_obj).stringify()
      }
    }
    let transport = JsFetchTransport::new()
    let opts : @runner.TestRunOptions = {
      variables: vars,
      fail_fast: true,
      default_timeout_ms: 30_000L,
      default_retry: 0,
      default_retry_interval_ms: 1_000L,
      follow_redirects: false,
      insecure_tls: false,
      hooks: make_js_hooks(),
    }
    let f_rep = @runner.run_test_document(doc, transport, opts)
    let exit_code : Int32 = if f_rep.passed { 0 } else { 2 }
    let report : @reporter.TestReport = {
      generated_at: @env.now().to_string(),
      exit_code,
      total_files: 1,
      passed_files: if f_rep.passed {
        1
      } else {
        0
      },
      failed_files: if f_rep.passed {
        0
      } else {
        1
      },
      elapsed_ms: f_rep.elapsed_ms,
      files: [f_rep],
    }
    let out : Map[String, Json] = Map([])
    out["exitCode"] = Json::number(exit_code.to_double())
    out["console"] = Json::string(
      @reporter.render_test_console(report, color=false),
    )
    out["report"] = @reporter.render_test_json(report)
    Json::object(out).stringify()
  })
}

///|
/// Execute a `.tide`/`.hurl` or single-URL benchmark asynchronously via JS Promise.
#export_name("run_bench_source_json")
pub fn run_bench_source_json(
  source : String,
  file : String,
  vars_json : String,
  concurrency : Int32,
  max_iterations : Int32,
) -> @js_async.Promise[String] {
  @js_async.Promise::from_async(() => {
    let vars = parse_vars_json(vars_json)
    let doc = @dsl.parse_document(source, file~) catch {
      e => {
        let err_obj : Map[String, Json] = Map([])
        err_obj["exitCode"] = Json::number(1.0)
        err_obj["error"] = Json::string("\{Repr(e)}")
        return Json::object(err_obj).stringify()
      }
    }
    let transport = JsFetchTransport::new()
    let rules = match doc.bench {
      Some(b) => b.thresholds
      None => []
    }
    let opts : @runner.BenchRunOptions = {
      load_model: @runner.LoadModel::ClosedConcurrency(
        if concurrency > 0 {
          concurrency
        } else {
          8
        },
      ),
      duration_ms: if max_iterations > 0 {
        None
      } else {
        Some(5_000L)
      },
      max_iterations: if max_iterations > 0 {
        Some(max_iterations.to_int64())
      } else {
        None
      },
      warmup_ms: 0L,
      workers: 1,
      assert_enabled: false,
      thresholds: rules,
      variables: vars,
      hooks: make_js_hooks(),
    }
    let report = @runner.run_bench_document(doc, transport, opts)
    let out : Map[String, Json] = Map([])
    out["exitCode"] = Json::number(report.exit_code.to_double())
    out["console"] = Json::string(
      @reporter.render_bench_console(report, color=false),
    )
    out["report"] = @reporter.render_bench_json(report)
    Json::object(out).stringify()
  })
}

///|
/// Run the full MoonBit CLI (100% parity with Native CLI) from a JSON-encoded argv array.
#export_name("run_cli_json")
pub fn run_cli_json(args_json : String) -> @js_async.Promise[Int32] {
  @js_async.Promise::from_async(() => {
    let args : Array[String] = []
    let parsed : Json? = Some(@json.parse(args_json)) catch { _ => None }
    match parsed {
      Some(Array(items)) =>
        for item in items {
          match item {
            String(s) => args.push(s)
            _ => args.push(item.stringify())
          }
        }
      _ => ()
    }
    @cli.run_cli(args)
  })
}
