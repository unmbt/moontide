///|
async test "M1 integration: check examples/checkout.tide and healthcheck.hurl" {
  // Missing vars -> exit 1
  let code_missing = @cli.run_cli(["check", "examples/checkout.tide"])
  assert_eq(code_missing, 1)
  // Provided vars -> exit 0 (zero network I/O)
  let code_ok = @cli.run_cli([
    "check", "examples/checkout.tide", "--var", "base_url=http://127.0.0.1:8080",
    "--var", "user=alice", "--var", "pass=secret",
  ])
  assert_eq(code_ok, 0)
  // healthcheck.hurl -> exit 0
  let code_hurl = @cli.run_cli([
    "check", "examples/healthcheck.hurl", "--var", "base_url=http://127.0.0.1:8080",
  ])
  assert_eq(code_hurl, 0)
  // JSON output mode
  let code_json = @cli.run_cli([
    "check", "examples/healthcheck.hurl", "--var", "base_url=http://127.0.0.1:8080",
    "--output", "json",
  ])
  assert_eq(code_json, 0)
}

///|
async test "M1 integration: loopback test, bench, and exit codes 0/1/2/3" {
  let addr = @socket.Addr::parse("127.0.0.1:0")
  let server = @http.Server::Server(addr, reuse_addr=true)
  defer server.close()
  let base_url = "http://\{server.local_addr()}"
  let ct_text : @http.Headers = Map([
    (@http.CaseInsensitiveString("Content-Type"), "text/plain"),
  ])
  let ct_json : @http.Headers = Map([
    (@http.CaseInsensitiveString("Content-Type"), "application/json"),
  ])
  let redir_hdr : @http.Headers = Map([
    (@http.CaseInsensitiveString("Location"), "/healthz"),
  ])
  @async.with_task_group(group => {
    group.spawn_bg(
      () => {
        server.run_forever((req, conn) => {
          let _body = conn.read_all()
          if req.path == "/ping" {
            conn.send_response(200, "OK", extra_headers=ct_text)
            conn.write(b"pong")
            conn.end_response()
          } else if req.path == "/healthz" {
            conn.send_response(200, "OK", extra_headers=ct_json)
            conn.write(b"{\"status\":\"ok\"}")
            conn.end_response()
          } else if req.path == "/api/v1/login" {
            conn.send_response(200, "OK", extra_headers=ct_json, cookies=[
              @http.Cookie::Cookie("JSESSIONID", "sess_xyz"),
            ])
            conn.write(b"{\"code\":0,\"data\":{\"token\":\"tok_live_999\"}}")
            conn.end_response()
          } else if req.path == "/api/v1/orders" {
            let auth = req.headers.get(
              @http.CaseInsensitiveString("authorization"),
            )
            if auth == Some("Bearer tok_live_999") {
              conn.send_response(201, "Created", extra_headers=ct_json)
              conn.write(b"{\"order_id\":\"ORD-12345\"}")
              conn.end_response()
            } else {
              conn.send_response(401, "Unauthorized")
              conn.write(b"{\"error\":\"unauthorized\"}")
              conn.end_response()
            }
          } else if req.path == "/redirect" {
            conn.send_response(302, "Found", extra_headers=redir_hdr)
            conn.end_response()
          } else {
            conn.send_response(404, "Not Found")
            conn.write(b"not found")
            conn.end_response()
          }
        })
      },
      no_wait=true,
      allow_failure=true,
    )
    // 1. Run real healthcheck.hurl against loopback server -> exit 0
    let c_health = @cli.run_cli([
      "test",
      "examples/healthcheck.hurl",
      "--var",
      "base_url=\{base_url}",
    ])
    assert_eq(c_health, 0)
    // 2. Run multi-step stateful checkout.tide (login -> capture token + cookie -> create order) -> exit 0
    let c_checkout = @cli.run_cli([
      "test",
      "examples/checkout.tide",
      "--var",
      "base_url=\{base_url}",
      "--var",
      "user=alice",
      "--var",
      "pass=secret",
    ])
    assert_eq(c_checkout, 0)
    // 3. Assertion failure -> exit 2
    let bad_doc = @dsl.parse_document(
      "GET \{base_url}/healthz\nHTTP 200\n[Asserts]\njsonpath \"$.status\" == \"down\"\n",
      file="fail.tide",
    )
    let transport = @native_http.NativeHttpTransport::new()
    defer transport.close()
    let t_opts : @runner.TestRunOptions = {
      variables: Map([]),
      fail_fast: true,
      default_timeout_ms: 5_000L,
      default_retry: 0,
      default_retry_interval_ms: 100L,
      follow_redirects: true,
      insecure_tls: false,
      hooks: {
        now_ms: () => @env.now().reinterpret_as_int64(),
        next_u64: () => 1UL,
      },
    }
    let fail_rep = @runner.run_test_document(bad_doc, transport, t_opts)
    assert_eq(fail_rep.passed, false)
    // 4. Redirect test (-L) -> follows 302 /redirect -> /healthz (200)
    let redir_doc = @dsl.parse_document(
      "GET \{base_url}/redirect\n[Options]\nlocation: true\nHTTP 200\n[Asserts]\njsonpath \"$.status\" == \"ok\"\n",
      file="redir.tide",
    )
    let redir_rep = @runner.run_test_document(redir_doc, transport, t_opts)
    assert_eq(redir_rep.passed, true)
    // 5. Single URL bench -> exit 0
    let c_bench_url = @cli.run_cli([
      "bench",
      "\{base_url}/ping",
      "-c",
      "8",
      "-n",
      "200",
      "--no-tui",
      "--threshold",
      "error_rate < 1%",
    ])
    assert_eq(c_bench_url, 0)
    // 6. Multi-step scenario bench -> exit 0 when thresholds met
    let c_bench_flow = @cli.run_cli([
      "bench",
      "examples/checkout.tide",
      "-c",
      "4",
      "-n",
      "40",
      "--no-tui",
      "--var",
      "base_url=\{base_url}",
      "--var",
      "user=alice",
      "--var",
      "pass=secret",
      "--threshold",
      "error_rate < 1%",
      "--threshold",
      "step.0.p99 < 5000ms",
    ])
    assert_eq(c_bench_flow, 0)
    // 7. Threshold breach -> exit 3
    let c_bench_breach = @cli.run_cli([
      "bench",
      "\{base_url}/ping",
      "-c",
      "4",
      "-n",
      "40",
      "--no-tui",
      "--threshold",
      "rps >= 999999999",
    ])
    assert_eq(c_bench_breach, 3)
    // 8. CLI invalid arg -> exit 1
    let c_bad_arg = @cli.run_cli(["bench", "--unknown-flag"])
    assert_eq(c_bad_arg, 1)
    let c_bad_rate = @cli.run_cli(["bench", "\{base_url}/ping", "-q", "0"])
    assert_eq(c_bad_rate, 1)
    let c_bad_dist = @cli.run_cli([
      "bench",
      "\{base_url}/ping",
      "--rate-distribution",
      "uniform",
    ])
    assert_eq(c_bad_dist, 1)
    let c_bad_jobs = @cli.run_cli([
      "test", "examples/healthcheck.hurl", "-j", "0",
    ])
    assert_eq(c_bad_jobs, 1)
  })
}

///|
async test "M2 integration: open-loop --rate (const/poisson), --jobs parallel test, JUnit XML, and full assertions" {
  let addr = @socket.Addr::parse("127.0.0.1:0")
  let server = @http.Server::Server(addr, reuse_addr=true)
  defer server.close()
  let base_url = "http://\{server.local_addr()}"
  let ct_html : @http.Headers = Map([
    (@http.CaseInsensitiveString("Content-Type"), "text/html; charset=utf-8"),
  ])
  let ct_json : @http.Headers = Map([
    (@http.CaseInsensitiveString("Content-Type"), "application/json"),
  ])
  @async.with_task_group(group => {
    group.spawn_bg(
      () => {
        server.run_forever((req, conn) => {
          let body = conn.read_all()
          if req.path == "/healthz" {
            conn.send_response(200, "OK", extra_headers=ct_json)
            conn.write(b"{\"status\":\"ok\"}")
            conn.end_response()
          } else if req.path == "/page" {
            conn.send_response(200, "OK", extra_headers=ct_html, cookies=[
              @http.Cookie::Cookie("csrf_cookie", "ck_42"),
            ])
            conn.write(
              b"<html><head><title>Moontide M2</title><meta name=\"csrf\" content=\"tok_m2\"></head><body><p>build-v2.0</p></body></html>",
            )
            conn.end_response()
          } else if req.path.has_prefix("/upload") {
            let ct = req.headers
              .get(@http.CaseInsensitiveString("content-type"))
              .unwrap_or("")
            if ct.contains("multipart/form-data") && body.length() > 0 {
              conn.send_response(200, "OK", extra_headers=ct_json)
              conn.write(b"{\"order_id\":\"ORD-9001\",\"uploaded\":true}")
              conn.end_response()
            } else {
              conn.send_response(400, "Bad Request")
              conn.write(b"bad multipart")
              conn.end_response()
            }
          } else {
            conn.send_response(200, "OK")
            conn.write(b"ok")
            conn.end_response()
          }
        })
      },
      no_wait=true,
      allow_failure=true,
    )
    // 1. Parallel --jobs 2 test execution + JUnit XML output to stdout (`-` or file)
    let c_jobs = @cli.run_cli([
      "test",
      "examples/healthcheck.hurl",
      "examples/healthcheck.hurl",
      "-j",
      "2",
      "--var",
      "base_url=\{base_url}",
      "--report-junit",
      "-",
    ])
    assert_eq(c_jobs, 0)
    // 2. Open-loop constant rate (-q 200/s) with auto non-TTY TUI degradation + JSON report
    let c_open_const = @cli.run_cli([
      "bench",
      "\{base_url}/healthz",
      "-q",
      "200/s",
      "--rate-distribution",
      "const",
      "-n",
      "12",
      "--report-json",
      "-",
    ])
    assert_eq(c_open_const, 0)
    // 3. Open-loop Poisson rate + warmup
    let c_open_poisson = @cli.run_cli([
      "bench",
      "\{base_url}/healthz",
      "--rate",
      "200",
      "--rate-distribution",
      "poisson",
      "-z",
      "120ms",
      "--warmup",
      "20ms",
      "--no-tui",
    ])
    assert_eq(c_open_poisson, 0)
    // 4. End-to-end M2 assertions: CSS attr, XPath, Regex, MultipartFormData, CSV, JSON Schema
    let m2_script =
      #|GET {{base_url}}/page
      #|HTTP 200
      #|[Captures]
      #|csrf: css "meta[name=csrf]" attr "content"
      #|ver: regex /build-(v[0-9]+\.[0-9]+)/
      #|[Asserts]
      #|xpath "string(//title)" == "Moontide M2"
      #|cookie "csrf_cookie" == "ck_42"
      #|
      #|POST {{base_url}}/upload?user={{csv("users.csv", "email")}}
      #|X-CSRF-Token: {{csrf}}
      #|[MultipartFormData]
      #|version: {{ver}}
      #|schema_file: file,schemas/order.schema.json; application/json
      #|HTTP 200
      #|[Asserts]
      #|jsonpath "$.uploaded" isBoolean
      #|jsonschema "schemas/order.schema.json"
    let doc = @dsl.parse_document(m2_script, file="m2_e2e.tide")
    let transport = @native_http.NativeHttpTransport::new()
    defer transport.close()
    let schema_text = @fs.read_text("schemas/order.schema.json")
    let schema_bytes = @fs.read_binary("schemas/order.schema.json")
    let vars : Map[String, @engine.Value] = Map([])
    vars["base_url"] = @engine.Value::Str(base_url)
    vars["__csv:users.csv"] = @engine.Value::Str(
      "email,role\nalice@dev.io,admin\n",
    )
    vars["__schema:schemas/order.schema.json"] = @engine.Value::Str(schema_text)
    vars["__file:schemas/order.schema.json"] = @engine.Value::Bytes(
      schema_bytes,
    )
    let rep = @runner.run_test_document(doc, transport, {
      variables: vars,
      fail_fast: true,
      default_timeout_ms: 5_000L,
      default_retry: 0,
      default_retry_interval_ms: 100L,
      follow_redirects: false,
      insecure_tls: false,
      hooks: {
        now_ms: () => @env.now().reinterpret_as_int64(),
        next_u64: () => 42UL,
      },
    })
    assert_true(rep.passed)
    assert_eq(rep.entries.length(), 2)
  })
}
