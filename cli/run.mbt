///|
async fn write_stdout(text : String) -> Unit {
  host_write_stdout(text)
}

///|
async fn write_stderr(text : String) -> Unit {
  host_write_stderr(text)
}

///|
fn is_ci_env() -> Bool {
  match host_get_env("CI") {
    Some(v) if !v.is_empty() && v != "false" && v != "0" => true
    _ => false
  }
}

///|
fn should_enable_tui(no_tui : Bool, json_to_stdout : Bool) -> Bool {
  if no_tui || json_to_stdout || is_ci_env() {
    return false
  }
  host_is_tty()
}

///|
fn resolve_color(mode : ColorMode) -> Bool {
  match mode {
    Always => true
    Never => false
    Auto =>
      match host_get_env("NO_COLOR") {
        Some(v) if !v.is_empty() => false
        _ => if is_ci_env() { false } else { host_is_tty() }
      }
  }
}

///|
fn make_live_hooks() -> @engine.DynamicHooks {
  let seed : Ref[UInt64] = Ref(
    match @env.rand(8) {
      Some(b) if b.length() >= 8 => {
        let mut s = 0UL
        for i in 0..<8 {
          s = (s << 8) | b[i].to_int().to_uint64()
        }
        if s == 0UL {
          0x9E3779B97F4A7C15UL
        } else {
          s
        }
      }
      _ => {
        let t = @env.now()
        if t == 0UL {
          0x9E3779B97F4A7C15UL
        } else {
          t
        }
      }
    },
  )
  {
    now_ms: () => @env.now().reinterpret_as_int64(),
    next_u64: () => {
      // xorshift64*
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
fn format_parse_error(err : @dsl.ParseError) -> String {
  match err {
    UnexpectedToken(message~, span~) =>
      "\{span.file}:\{span.line}:\{span.column}: parse error: \{message}"
    UnexpectedEof(expected~, span~) =>
      "\{span.file}:\{span.line}:\{span.column}: unexpected EOF, expected \{expected}"
    InvalidSection(name~, span~) =>
      "\{span.file}:\{span.line}:\{span.column}: invalid section [\{name}]"
    InvalidThreshold(detail~, span~) =>
      "\{span.file}:\{span.line}:\{span.column}: invalid threshold: \{detail}"
  }
}

///|
fn build_url_bench_doc(
  url : String,
  http_method : String,
  headers : Array[(String, String)],
  data : String?,
  location : Bool,
  insecure : Bool,
) -> @dsl.TideDocument {
  let span : @dsl.SourceSpan = {
    file: url,
    line: 1,
    column: 1,
    offset: 0,
    length: 1,
  }
  let meth : @dsl.HttpMethod = match http_method {
    "GET" => Get
    "HEAD" => Head
    "POST" => Post
    "PUT" => Put
    "DELETE" => Delete
    "CONNECT" => Connect
    "OPTIONS" => Options
    "TRACE" => Trace
    "PATCH" => Patch
    other => Custom(other)
  }
  let hdrs : Array[@dsl.KeyValue] = []
  for h in headers {
    hdrs.push({ key: h.0, value: h.1, span, })
  }
  let body : @dsl.RequestBody = match data {
    Some(d) => Text(d)
    None => Empty
  }
  let opts : @dsl.EntryOptions = {
    name: Some("request"),
    timeout_ms: None,
    delay_ms: None,
    retry: None,
    retry_interval_ms: None,
    location: if location {
      Some(true)
    } else {
      None
    },
    insecure: if insecure {
      Some(true)
    } else {
      None
    },
  }
  {
    file: url,
    entries: [
      {
        index: 0,
        request: {
          http_method: meth,
          url,
          headers: hdrs,
          query_params: [],
          body,
          options: opts,
          span,
        },
        response: None,
        span,
      },
    ],
    bench: None,
  }
}

///|
fn resolve_proxy(explicit : String?) -> String? {
  match explicit {
    Some(p) => Some(p)
    None =>
      match host_get_env("HTTPS_PROXY") {
        Some(v) if !v.is_empty() => Some(v)
        _ =>
          match host_get_env("HTTP_PROXY") {
            Some(v) if !v.is_empty() => Some(v)
            _ => None
          }
      }
  }
}

///|
async fn write_output_file(
  path : String,
  content : String,
) -> Result[Unit, String] {
  if path == "-" {
    write_stdout(content)
    Ok(())
  } else {
    match host_write_text(path, content) {
      Ok(_) => Ok(())
      Err(e) => Err("failed to write '\{path}': \{e}")
    }
  }
}

///|
/// Execute moontide CLI with explicit `args` (excluding argv[0]), returning exit code `0|1|2|3`.
pub async fn run_cli(args : Array[String]) -> Int32 {
  let cmd = match parse_cli_args(args) {
    Ok(c) => c
    Err(msg) => {
      write_stderr("error: \{msg}\n")
      return @lib.ExitCode::CliOrSyntaxError.code()
    }
  }
  match cmd {
    Help => {
      write_stdout(help_text())
      @lib.ExitCode::Ok.code()
    }
    Version => {
      write_stdout("moontide \{@lib.version} (\{host_backend_name()})\n")
      @lib.ExitCode::Ok.code()
    }
    Check(files~, output~, global~) => {
      let vars = match load_variables(global) {
        Ok(v) => v
        Err(msg) => {
          write_stderr("error: \{msg}\n")
          return @lib.ExitCode::CliOrSyntaxError.code()
        }
      }
      let provided : Array[String] = []
      vars.each((k, _) => provided.push(k))
      let mut has_error = false
      let json_diags : Array[Json] = []
      for file in files {
        let src = match host_read_text(file) {
          Ok(s) => s
          Err(e) => {
            has_error = true
            let msg = "failed to read '\{file}': \{e}"
            if output is Human {
              write_stderr("error: \{msg}\n")
            } else {
              let d : Map[String, Json] = Map([])
              d["file"] = Json::string(file)
              d["message"] = Json::string(msg)
              json_diags.push(Json::object(d))
            }
            continue
          }
        }
        let doc = @dsl.parse_document(src, file~) catch {
          e => {
            has_error = true
            let msg = format_parse_error(e)
            if output is Human {
              write_stderr("\{msg}\n")
            } else {
              let d : Map[String, Json] = Map([])
              d["file"] = Json::string(file)
              d["message"] = Json::string(msg)
              json_diags.push(Json::object(d))
            }
            continue
          }
        }
        let diags = @dsl.check_document(doc, provided_vars=provided)
        for d in diags {
          if d.severity == @dsl.DiagnosticSeverity::Error {
            has_error = true
          }
          if output is Human {
            write_stderr(
              "\{d.span.file}:\{d.span.line}:\{d.span.column} [\{d.code}] \{d.message}\n",
            )
          } else {
            let dobj : Map[String, Json] = Map([])
            dobj["file"] = Json::string(d.span.file)
            dobj["line"] = Json::number(d.span.line.to_double())
            dobj["column"] = Json::number(d.span.column.to_double())
            dobj["code"] = Json::string(d.code)
            dobj["message"] = Json::string(d.message)
            json_diags.push(Json::object(dobj))
          }
        }
      }
      let exit_code = if has_error {
        @lib.ExitCode::CliOrSyntaxError.code()
      } else {
        @lib.ExitCode::Ok.code()
      }
      if output is Json {
        let summary : Map[String, Json] = Map([])
        summary["filesChecked"] = Json::number(files.length().to_double())
        summary["passed"] = Json::boolean(!has_error)
        let root : Map[String, Json] = Map([])
        root["schemaVersion"] = Json::number(1.0)
        root["tool"] = Json::string("moontide")
        root["mode"] = Json::string("check")
        root["generatedAt"] = Json::string(@env.now().to_string())
        root["exitCode"] = Json::number(exit_code.to_double())
        root["summary"] = Json::object(summary)
        root["steps"] = Json::array([])
        root["thresholds"] = Json::array([])
        root["diagnostics"] = Json::array(json_diags)
        write_stdout("\{Json::object(root).stringify(indent=2)}\n")
      } else if !has_error {
        write_stdout("OK: \{files.length()} file(s) checked\n")
      }
      exit_code
    }
    Fmt(files~, write~, check~, global~) => {
      ignore(global)
      let mut any_diff = false
      for file in files {
        let src = match host_read_text(file) {
          Ok(s) => s
          Err(e) => {
            write_stderr("error: failed to read '\{file}': \{e}\n")
            return @lib.ExitCode::CliOrSyntaxError.code()
          }
        }
        let doc = @dsl.parse_document(src, file~) catch {
          e => {
            write_stderr("\{format_parse_error(e)}\n")
            return @lib.ExitCode::CliOrSyntaxError.code()
          }
        }
        let formatted = @dsl.format_document(doc)
        if check {
          if formatted != src {
            any_diff = true
            write_stderr("fmt: \{file} needs formatting\n")
          }
        } else if write {
          match write_output_file(file, formatted) {
            Ok(_) => ()
            Err(msg) => {
              write_stderr("error: \{msg}\n")
              return @lib.ExitCode::CliOrSyntaxError.code()
            }
          }
        } else {
          write_stdout(formatted)
        }
      }
      if check && any_diff {
        @lib.ExitCode::CliOrSyntaxError.code()
      } else {
        @lib.ExitCode::Ok.code()
      }
    }
    Test(
      files~,
      jobs~,
      fail_fast~,
      retry~,
      retry_interval_ms~,
      max_time_ms~,
      location~,
      insecure~,
      proxy~,
      dry_run~,
      report_json~,
      report_junit~,
      global~,
    ) => {
      let vars = match load_variables(global) {
        Ok(v) => v
        Err(msg) => {
          write_stderr("error: \{msg}\n")
          return @lib.ExitCode::CliOrSyntaxError.code()
        }
      }
      let docs : Array[@dsl.TideDocument] = []
      for file in files {
        let src = match host_read_text(file) {
          Ok(s) => s
          Err(e) => {
            write_stderr("error: failed to read '\{file}': \{e}\n")
            return @lib.ExitCode::CliOrSyntaxError.code()
          }
        }
        let doc = @dsl.parse_document(src, file~) catch {
          e => {
            write_stderr("\{format_parse_error(e)}\n")
            return @lib.ExitCode::CliOrSyntaxError.code()
          }
        }
        if !dry_run {
          match preload_sandboxed_files(doc, global.file_root, vars) {
            Ok(_) => ()
            Err(msg) => {
              write_stderr("error: \{msg}\n")
              return @lib.ExitCode::CliOrSyntaxError.code()
            }
          }
        }
        docs.push(doc)
      }
      let hooks = make_live_hooks()
      if dry_run {
        for doc in docs {
          write_stdout(
            "DRY-RUN \{doc.file} (\{doc.entries.length()} entries)\n",
          )
          let ctx = @engine.EvalContext::new()
          vars.each((k, v) => ctx.vars[k] = v)
          for entry in doc.entries {
            write_stdout("  #\{entry.index + 1} \{entry.request.url}\n")
            if global.very_verbose {
              let hdrs : Array[(String, String)] = []
              for h in entry.request.headers {
                hdrs.push((h.key, h.value))
              }
              for rh in @reporter.redact_headers(hdrs) {
                write_stdout("    \{rh.0}: \{rh.1}\n")
              }
            }
          }
        }
        return @lib.ExitCode::Ok.code()
      }
      let (transport, close_transport) = host_create_transport(
        resolve_proxy(proxy),
        128,
      )
      defer close_transport()
      let opts : @runner.TestRunOptions = {
        variables: vars,
        fail_fast,
        default_timeout_ms: max_time_ms,
        default_retry: retry,
        default_retry_interval_ms: retry_interval_ms,
        follow_redirects: location,
        insecure_tls: insecure,
        hooks,
      }
      let suite_start = @env.now().reinterpret_as_int64()
      let file_reports = @runner.run_test_documents(
        docs,
        transport,
        opts,
        jobs~,
      )
      let mut passed_files : Int32 = 0
      let mut failed_files : Int32 = 0
      for f_rep in file_reports {
        if global.verbose && report_json != Some("-") {
          for ev in f_rep.entries {
            let status_tag = if ev.passed { "OK" } else { "FAIL" }
            write_stdout(
              "  [\{status_tag}] \{f_rep.file} entry #\{ev.entry_index + 1} (captures=\{ev.captures.length()}, asserts=\{ev.asserts.length()})\n",
            )
          }
        }
        if f_rep.passed {
          passed_files = passed_files + 1
        } else {
          failed_files = failed_files + 1
        }
      }
      let suite_elapsed = @env.now().reinterpret_as_int64() - suite_start
      let exit_code = if failed_files > 0 {
        @lib.ExitCode::RuntimeOrAssertError.code()
      } else {
        @lib.ExitCode::Ok.code()
      }
      let report : @reporter.TestReport = {
        generated_at: suite_start.to_string(),
        exit_code,
        total_files: file_reports.length(),
        passed_files,
        failed_files,
        elapsed_ms: if suite_elapsed >= 0L {
          suite_elapsed
        } else {
          0L
        },
        files: file_reports,
      }
      let json_to_stdout = report_json == Some("-")
      if !json_to_stdout {
        write_stdout(
          @reporter.render_test_console(
            report,
            color=resolve_color(global.color),
          ),
        )
      }
      match report_json {
        Some(path) => {
          let payload = "\{@reporter.render_test_json(report).stringify(indent=2)}\n"
          match write_output_file(path, payload) {
            Ok(_) => ()
            Err(msg) => write_stderr("error: \{msg}\n")
          }
        }
        None => ()
      }
      match report_junit {
        Some(path) =>
          match write_output_file(path, @reporter.render_junit_xml(report)) {
            Ok(_) => ()
            Err(msg) => write_stderr("error: \{msg}\n")
          }
        None => ()
      }
      exit_code
    }
    Bench(
      target~,
      concurrency~,
      duration_ms~,
      requests~,
      rate_per_sec~,
      rate_distribution~,
      warmup_ms~,
      assert_enabled~,
      thresholds~,
      http_method~,
      headers~,
      data~,
      location~,
      insecure~,
      proxy~,
      no_tui~,
      report_json~,
      global~,
    ) => {
      let vars = match load_variables(global) {
        Ok(v) => v
        Err(msg) => {
          write_stderr("error: \{msg}\n")
          return @lib.ExitCode::CliOrSyntaxError.code()
        }
      }
      let is_url = target.has_prefix("http://") || target.has_prefix("https://")
      let doc = if is_url {
        build_url_bench_doc(
          target, http_method, headers, data, location, insecure,
        )
      } else {
        let src = match host_read_text(target) {
          Ok(s) => s
          Err(e) => {
            write_stderr("error: failed to read '\{target}': \{e}\n")
            return @lib.ExitCode::CliOrSyntaxError.code()
          }
        }
        let parsed = @dsl.parse_document(src, file=target) catch {
          e => {
            write_stderr("\{format_parse_error(e)}\n")
            return @lib.ExitCode::CliOrSyntaxError.code()
          }
        }
        match preload_sandboxed_files(parsed, global.file_root, vars) {
          Ok(_) => ()
          Err(msg) => {
            write_stderr("error: \{msg}\n")
            return @lib.ExitCode::CliOrSyntaxError.code()
          }
        }
        parsed
      }
      // Merge [Bench] defaults with CLI overrides (CLI always wins)
      let doc_conc = doc.bench.bind(b => b.concurrency)
      let doc_dur = doc.bench.bind(b => b.duration_ms)
      let doc_reqs = doc.bench.bind(b => b.requests)
      let doc_rate = doc.bench.bind(b => b.rate_per_sec)
      let doc_warmup = doc.bench.bind(b => b.warmup_ms)
      let doc_assert = doc.bench.bind(b => b.assert_enabled)
      let eff_conc = concurrency.unwrap_or(doc_conc.unwrap_or(50))
      let eff_rate : Double? = match rate_per_sec {
        Some(r) => Some(r)
        None => if concurrency is Some(_) { None } else { doc_rate }
      }
      let load_model : @runner.LoadModel = match eff_rate {
        Some(qps) =>
          match rate_distribution {
            Const => @runner.LoadModel::OpenConstantRate(qps~)
            Poisson => @runner.LoadModel::OpenPoissonRate(qps~)
          }
        None => @runner.LoadModel::ClosedConcurrency(eff_conc)
      }
      let eff_reqs : Int64? = match requests {
        Some(r) => Some(r)
        None => if duration_ms is Some(_) { None } else { doc_reqs }
      }
      let eff_dur : Int64? = match duration_ms {
        Some(d) => Some(d)
        None => if requests is Some(_) { None } else { doc_dur }
      }
      let eff_warmup = match warmup_ms {
        Some(w) => w
        None => if requests is Some(_) { 0L } else { doc_warmup.unwrap_or(0L) }
      }
      let eff_assert = assert_enabled.unwrap_or(doc_assert.unwrap_or(false))
      let eff_rules : Array[@dsl.ThresholdRule] = []
      if thresholds.is_empty() {
        match doc.bench {
          Some(b) =>
            for r in b.thresholds {
              eff_rules.push(r)
            }
          None => ()
        }
      } else {
        for expr in thresholds {
          let rule = @dsl.parse_threshold_rule(expr, file="<cli>") catch {
            e => {
              write_stderr("\{format_parse_error(e)}\n")
              return @lib.ExitCode::CliOrSyntaxError.code()
            }
          }
          eff_rules.push(rule)
        }
      }
      let (transport, close_transport) = host_create_transport(
        resolve_proxy(proxy),
        if eff_conc > 128 {
          eff_conc * 2
        } else {
          128
        },
      )
      defer close_transport()
      let bench_opts : @runner.BenchRunOptions = {
        load_model,
        duration_ms: eff_dur,
        max_iterations: eff_reqs,
        warmup_ms: eff_warmup,
        workers: 1,
        assert_enabled: eff_assert,
        thresholds: eff_rules,
        variables: vars,
        hooks: make_live_hooks(),
      }
      let json_to_stdout = report_json == Some("-")
      let use_tui = should_enable_tui(no_tui, json_to_stdout)
      let report = host_run_bench(doc, transport, bench_opts, use_tui)
      if !json_to_stdout {
        write_stdout(
          @reporter.render_bench_console(
            report,
            color=resolve_color(global.color),
          ),
        )
      }
      match report_json {
        Some(path) => {
          let payload = "\{@reporter.render_bench_json(report).stringify(indent=2)}\n"
          match write_output_file(path, payload) {
            Ok(_) => ()
            Err(msg) => write_stderr("error: \{msg}\n")
          }
        }
        None => ()
      }
      report.exit_code
    }
  }
}
