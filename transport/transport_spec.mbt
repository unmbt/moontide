///|
/// Negotiated or requested HTTP wire protocol.
#derive(Eq, Debug)
pub(all) enum HttpProtocol {
  Http11
  Http2
  Http3
}

///|
/// Fine-grained phase timings for a single HTTP exchange (in microseconds).
#derive(Eq, Debug)
pub(all) struct TimingBreakdown {
  dns_us : Int64
  tcp_connect_us : Int64
  tls_handshake_us : Int64
  ttfb_us : Int64
  body_transfer_us : Int64
  total_us : Int64
}

///|
/// Zeroed timing breakdown helper for tests and defaults.
pub fn TimingBreakdown::zero() -> TimingBreakdown {
  {
    dns_us: 0L,
    tcp_connect_us: 0L,
    tls_handshake_us: 0L,
    ttfb_us: 0L,
    body_transfer_us: 0L,
    total_us: 0L,
  }
}

///|
/// Concrete HTTP request sent across a `Transport`.
#derive(Eq, Debug)
pub(all) struct HttpRequest {
  http_method : String
  url : String
  headers : Array[(String, String)]
  body : Bytes
  timeout_ms : Int64
  follow_redirects : Bool
  insecure_tls : Bool
  protocol : HttpProtocol
}

///|
/// Concrete HTTP response returned by a `Transport`.
#derive(Eq, Debug)
pub(all) struct HttpResponse {
  protocol : HttpProtocol
  status : Int32
  headers : Array[(String, String)]
  body : Bytes
  timing : TimingBreakdown
}

///|
/// Structured transport-layer failure categories for accurate benchmark error breakdown.
#derive(Eq, Debug)
pub(all) suberror TransportError {
  DnsFailed(host~ : String, detail~ : String)
  ConnectFailed(host~ : String, detail~ : String)
  TlsFailed(detail~ : String)
  Timeout(elapsed_ms~ : Int64)
  ProtocolError(detail~ : String)
  Cancelled
  InvalidRequest(detail~ : String)
}

///|
/// Target-agnostic async transport boundary separating execution logic from host I/O.
/// Native implementations bind to `moonbitlang/core/async`; JS implementations bind
/// to Node.js (`node:http`/`undici`), Bun, or Browser `fetch` Promises.
pub(open) trait Transport {
  async fn send(Self, HttpRequest) -> HttpResponse raise TransportError
}

///|
/// Look up the first response header matching `name` case-insensitively.
declare pub fn HttpResponse::header(
  self : HttpResponse,
  name : String,
) -> String?

///|
/// Decode the response body as UTF-8 text.
declare pub fn HttpResponse::body_text(
  self : HttpResponse,
) -> String raise TransportError
