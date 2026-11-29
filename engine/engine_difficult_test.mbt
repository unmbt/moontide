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
