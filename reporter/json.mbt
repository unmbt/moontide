///|
fn latency_to_json(l : @stats.LatencySummary) -> Json {
  let obj : Map[String, Json] = Map([])
  obj["count"] = Json::number(l.count.to_double())
  obj["minUs"] = Json::number(l.min_us.to_double())
  obj["meanUs"] = Json::number(l.mean_us)
  obj["p50Us"] = Json::number(l.p50_us.to_double())
  obj["p75Us"] = Json::number(l.p75_us.to_double())
  obj["p90Us"] = Json::number(l.p90_us.to_double())
  obj["p95Us"] = Json::number(l.p95_us.to_double())
  obj["p99Us"] = Json::number(l.p99_us.to_double())
  obj["p999Us"] = Json::number(l.p999_us.to_double())
  obj["maxUs"] = Json::number(l.max_us.to_double())
  Json::object(obj)
}

///|
fn assert_outcome_to_json(a : @engine.AssertOutcome) -> Json {
  let obj : Map[String, Json] = Map([])
  obj["passed"] = Json::boolean(a.passed)
  obj["query"] = Json::string(a.query_display)
  obj["expected"] = Json::string(a.expected_display)
  obj["actual"] = Json::string(a.actual_display)
  match a.message {
    Some(m) => obj["message"] = Json::string(m)
    None => ()
  }
  obj["line"] = Json::number(a.span.line.to_double())
  obj["column"] = Json::number(a.span.column.to_double())
  Json::object(obj)
}

///|
/// Render schema-v1 JSON report for `moontide test --report-json`.
pub fn render_test_json(report : TestReport) -> Json {
  let summary : Map[String, Json] = Map([])
  summary["totalFiles"] = Json::number(report.total_files.to_double())
  summary["passedFiles"] = Json::number(report.passed_files.to_double())
  summary["failedFiles"] = Json::number(report.failed_files.to_double())
  summary["elapsedMs"] = Json::number(report.elapsed_ms.to_double())
  let steps : Array[Json] = []
  let diagnostics : Array[Json] = []
  for f in report.files {
    let fobj : Map[String, Json] = Map([])
    fobj["file"] = Json::string(f.file)
    fobj["passed"] = Json::boolean(f.passed)
    fobj["elapsedMs"] = Json::number(f.elapsed_ms.to_double())
    match f.error {
      Some(e) => {
        fobj["error"] = Json::string(e)
        let d : Map[String, Json] = Map([])
        d["file"] = Json::string(f.file)
        d["message"] = Json::string(e)
        diagnostics.push(Json::object(d))
      }
      None => ()
    }
    let entries_json : Array[Json] = []
    for e in f.entries {
      let eobj : Map[String, Json] = Map([])
      eobj["entryIndex"] = Json::number(e.entry_index.to_double())
      eobj["statusMatched"] = Json::boolean(e.status_matched)
      eobj["passed"] = Json::boolean(e.passed)
      let asserts_json : Array[Json] = []
      for a in e.asserts {
        asserts_json.push(assert_outcome_to_json(a))
      }
      eobj["asserts"] = Json::array(asserts_json)
      entries_json.push(Json::object(eobj))
    }
    fobj["entries"] = Json::array(entries_json)
    steps.push(Json::object(fobj))
  }
  let root : Map[String, Json] = Map([])
  root["schemaVersion"] = Json::number(1.0)
  root["tool"] = Json::string("moontide")
  root["mode"] = Json::string("test")
  root["generatedAt"] = Json::string(report.generated_at)
  root["exitCode"] = Json::number(report.exit_code.to_double())
  root["summary"] = Json::object(summary)
  root["steps"] = Json::array(steps)
  root["thresholds"] = Json::array([])
  root["diagnostics"] = Json::array(diagnostics)
  Json::object(root)
}

///|
/// Render schema-v1 JSON report for `moontide bench --report-json`.
pub fn render_bench_json(report : BenchReport) -> Json {
  let s = report.summary
  let status_obj : Map[String, Json] = Map([])
  s.status_codes.each((code, cnt) => {
    status_obj[code.to_string()] = Json::number(cnt.to_double())
  })
  let err_obj : Map[String, Json] = Map([])
  s.error_counts.each((cat, cnt) => err_obj[cat] = Json::number(cnt.to_double()))
  let summary : Map[String, Json] = Map([])
  summary["target"] = Json::string(report.target)
  summary["elapsedMs"] = Json::number(s.elapsed_ms.to_double())
  summary["totalRequests"] = Json::number(s.total_requests.to_double())
  summary["totalErrors"] = Json::number(s.total_errors.to_double())
  summary["totalBytesReceived"] = Json::number(
    s.total_bytes_received.to_double(),
  )
  summary["rps"] = Json::number(s.rps)
  summary["throughputBytesPerSec"] = Json::number(s.throughput_bytes_per_sec)
  summary["statusCodes"] = Json::object(status_obj)
  summary["errorCounts"] = Json::object(err_obj)
  summary["latency"] = latency_to_json(s.latency)
  let steps : Array[Json] = []
  for st in s.steps {
    let st_obj : Map[String, Json] = Map([])
    st_obj["stepIndex"] = Json::number(st.step_index.to_double())
    st_obj["stepName"] = Json::string(st.step_name)
    st_obj["requests"] = Json::number(st.requests.to_double())
    st_obj["errors"] = Json::number(st.errors.to_double())
    st_obj["rps"] = Json::number(st.rps)
    st_obj["latency"] = latency_to_json(st.latency)
    steps.push(Json::object(st_obj))
  }
  let thresholds : Array[Json] = []
  for t in report.thresholds {
    let t_obj : Map[String, Json] = Map([])
    t_obj["rule"] = Json::string(t.rule_display)
    t_obj["passed"] = Json::boolean(t.passed)
    t_obj["actual"] = Json::string(t.actual_display)
    t_obj["expected"] = Json::string(t.expected_display)
    thresholds.push(Json::object(t_obj))
  }
  let root : Map[String, Json] = Map([])
  root["schemaVersion"] = Json::number(1.0)
  root["tool"] = Json::string("moontide")
  root["mode"] = Json::string("bench")
  root["generatedAt"] = Json::string(report.generated_at)
  root["exitCode"] = Json::number(report.exit_code.to_double())
  root["summary"] = Json::object(summary)
  root["steps"] = Json::array(steps)
  root["thresholds"] = Json::array(thresholds)
  root["diagnostics"] = Json::array([])
  Json::object(root)
}
