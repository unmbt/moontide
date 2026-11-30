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
  })
}
