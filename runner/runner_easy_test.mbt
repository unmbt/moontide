///|
struct StubTransport {
  status : Int32
  body : Bytes
}

///|
impl @transport.Transport for StubTransport with fn send(self, _req) {
  {
    protocol: @transport.HttpProtocol::Http11,
    status: self.status,
    headers: [("Content-Type", "application/json")],
    body: self.body,
    timing: @transport.TimingBreakdown::zero(),
  }
}

///|
test "FR-005 easy: async run_test_document type-checks against injected FakeTransport" {
  let span : @dsl.SourceSpan = {
    file: "health.hurl",
    line: 1,
    column: 1,
    offset: 0,
    length: 1,
  }
  let doc : @dsl.TideDocument = {
    file: "health.hurl",
    entries: [
      {
        index: 0,
        request: {
          http_method: @dsl.HttpMethod::Get,
          url: "http://127.0.0.1:8080/healthz",
          headers: [],
          query_params: [],
          body: @dsl.RequestBody::Empty,
          options: @dsl.EntryOptions::default(),
          span,
        },
        response: Some({
          version: @dsl.HttpVersionMatcher::Any,
          status: @dsl.StatusMatcher::Exact(200),
          captures: [],
          asserts: [],
          span,
        }),
        span,
      },
    ],
    bench: None,
  }
  let stub : StubTransport = { status: 200, body: b"{\"status\":\"ok\"}", }
  let opts : @runner.TestRunOptions = {
    variables: {},
    fail_fast: true,
    default_timeout_ms: 5_000L,
    default_retry: 0,
    default_retry_interval_ms: 1_000L,
    follow_redirects: false,
    insecure_tls: false,
    hooks: { now_ms: () => 1_700_000_000_000L, next_u64: () => 7UL, },
  }
  let _job : async () -> @reporter.FileTestReport = async fn() {
    @runner.run_test_document(doc, stub, opts)
  }
  assert_eq(doc.entries.length(), 1)
}
