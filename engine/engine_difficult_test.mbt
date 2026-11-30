///|
test "FR-003 difficult: supports negated predicate and status class matcher" {
  let span : @dsl.SourceSpan = {
    file: "neg.tide",
    line: 1,
    column: 1,
    offset: 0,
    length: 1,
  }
  let entry : @dsl.Entry = {
    index: 0,
    request: {
      http_method: @dsl.HttpMethod::Get,
      url: "https://api.example.com/items",
      headers: [],
      query_params: [],
      body: @dsl.RequestBody::Empty,
      options: @dsl.EntryOptions::default(),
      span,
    },
    response: Some({
      version: @dsl.HttpVersionMatcher::Http11,
      status: @dsl.StatusMatcher::Class(2),
      captures: [],
      asserts: [
        {
          query: @dsl.QueryExpr::Header("X-Error"),
          negated: true,
          predicate: @dsl.Predicate::Exists,
          span,
        },
      ],
      span,
    }),
    span,
  }
  let resp : @transport.HttpResponse = {
    protocol: @transport.HttpProtocol::Http11,
    status: 204,
    headers: [],
    body: b"",
    timing: @transport.TimingBreakdown::zero(),
  }
  let ctx = @engine.EvalContext::new()
  let ev = @engine.evaluate_entry(entry, resp, ctx, run_asserts=true)
  assert_true(ev.status_matched)
  assert_true(ev.passed)
}

///|
test "FR-002/FR-003 difficult: uuid, random_int, escaped braces, sha256, cookie, and count asserts" {
  let ctx = @engine.EvalContext::new()
  ctx.vars["host"] = @engine.Value::Str("http://127.0.0.1:8080")
  let hooks : @engine.DynamicHooks = {
    now_ms: () => 1_700_000_000_000L,
    next_u64: () => 0x0123456789ABCDEFUL,
  }
  let u = @engine.render_template("{{uuid()}}", ctx, hooks)
  assert_eq(u.length(), 36)
  assert_eq(u[14], 52) // '4' version nibble
  let r = @engine.render_template("{{random_int(10, 20)}}", ctx, hooks)
  assert_true(r.length() == 2)
  let esc = @engine.render_template("\\{{literal}}", ctx, hooks)
  assert_eq(esc, "{{literal}}")
  // Test full entry evaluation with sha256, cookie, matches, count ==
  let src =
    #|GET {{host}}/items
    #|HTTP 200
    #|[Captures]
    #|sid: cookie "SID"
    #|digest: sha256
    #|[Asserts]
    #|jsonpath "$.items" isCollection
    #|jsonpath "$.items" count == 2
    #|jsonpath "$.order_id" matches "^ORD-[0-9]+$"
    #|sha256 == "f10d409f6d74f4c85595605e862bf741b179369156368923fb8d36f4dc033443"
  let doc = @dsl.parse_document(src, file="eval.tide")
  let body_bytes = b"{\"order_id\":\"ORD-42\",\"items\":[\"a\",\"b\"]}"
  let resp : @transport.HttpResponse = {
    protocol: @transport.HttpProtocol::Http11,
    status: 200,
    headers: [("Set-Cookie", "SID=cookie_val; Path=/; HttpOnly")],
    body: body_bytes,
    timing: @transport.TimingBreakdown::zero(),
  }
  let ev = @engine.evaluate_entry(doc.entries[0], resp, ctx, run_asserts=true)
  assert_eq(ev.captures.get("sid"), Some(@engine.Value::Str("cookie_val")))
  assert_eq(ev.asserts[0].passed, true)
  assert_eq(ev.asserts[1].passed, true)
  assert_eq(ev.asserts[2].passed, true)
  assert_eq(ctx.cookies.get("SID"), Some("cookie_val"))
}
