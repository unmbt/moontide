///|
test "FR-002 mid: raises UnboundVariable when variable is missing" {
  let ctx = @engine.EvalContext::new()
  let hooks : @engine.DynamicHooks = { now_ms: () => 0L, next_u64: () => 1UL, }
  try @engine.render_template("Bearer {{token}}", ctx, hooks) catch {
    @engine.EvalError::UnboundVariable(name~) => assert_eq(name, "token")
    _ => fail("expected UnboundVariable")
  } noraise {
    _ => fail("expected EvalError")
  }
}

///|
test "FR-003 mid: captures jsonpath token and evaluates duration assertion" {
  let span : @dsl.SourceSpan = {
    file: "checkout.tide",
    line: 1,
    column: 1,
    offset: 0,
    length: 1,
  }
  let entry : @dsl.Entry = {
    index: 0,
    request: {
      http_method: @dsl.HttpMethod::Post,
      url: "https://api.example.com/login",
      headers: [],
      query_params: [],
      body: @dsl.RequestBody::Empty,
      options: @dsl.EntryOptions::default(),
      span,
    },
    response: Some({
      version: @dsl.HttpVersionMatcher::Any,
      status: @dsl.StatusMatcher::Exact(200),
      captures: [
        {
          name: "token",
          query: @dsl.QueryExpr::JsonPath("$.data.token"),
          span,
        },
      ],
      asserts: [
        {
          query: @dsl.QueryExpr::Duration,
          negated: false,
          predicate: @dsl.Predicate::LessThan(@dsl.AssertValue::Int(300L)),
          span,
        },
      ],
      span,
    }),
    span,
  }
  let resp : @transport.HttpResponse = {
    protocol: @transport.HttpProtocol::Http11,
    status: 200,
    headers: [("Content-Type", "application/json")],
    body: b"{\"data\":{\"token\":\"tok_123\"}}",
    timing: {
      dns_us: 1000L,
      tcp_connect_us: 2000L,
      tls_handshake_us: 3000L,
      ttfb_us: 10000L,
      body_transfer_us: 500L,
      total_us: 16500L,
    },
  }
  let ctx = @engine.EvalContext::new()
  let ev = @engine.evaluate_entry(entry, resp, ctx, run_asserts=true)
  assert_true(ev.passed)
  assert_eq(ev.captures.get("token"), Some(@engine.Value::Str("tok_123")))
}
