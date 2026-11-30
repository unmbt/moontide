///|
struct FakeTransport {
  response : @transport.HttpResponse
}

///|
impl @transport.Transport for FakeTransport with fn send(self, _req) {
  self.response
}

///|
async fn send_probe(
  t : &@transport.Transport,
  req : @transport.HttpRequest,
) -> @transport.HttpResponse raise @transport.TransportError {
  t.send(req)
}

///|
test "API-002 easy: custom async Transport trait type-checks for Native and JS" {
  let fake : FakeTransport = {
    response: {
      protocol: @transport.HttpProtocol::Http11,
      status: 200,
      headers: [("Content-Type", "application/json")],
      body: b"{\"ok\":true}",
      timing: {
        dns_us: 500L,
        tcp_connect_us: 1200L,
        tls_handshake_us: 0L,
        ttfb_us: 2500L,
        body_transfer_us: 300L,
        total_us: 4500L,
      },
    },
  }
  let req : @transport.HttpRequest = {
    http_method: "GET",
    url: "http://127.0.0.1:8080/healthz",
    headers: [],
    body: b"",
    timeout_ms: 5000L,
    follow_redirects: false,
    insecure_tls: false,
    protocol: @transport.HttpProtocol::Http11,
  }
  let _runner : async () -> @transport.HttpResponse = async fn() {
    send_probe(fake, req)
  }
  assert_eq(fake.response.status, 200)
  assert_eq(fake.response.timing.total_us, 4500L)
  assert_eq(fake.response.header("content-type"), Some("application/json"))
  assert_eq(fake.response.header("X-Missing"), None)
  assert_eq(fake.response.body_text(), "{\"ok\":true}")
}
