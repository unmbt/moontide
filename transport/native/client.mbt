///|
/// High-performance Native HTTP/1.1 + HTTPS Keep-Alive Transport backed by `moonbitlang/core/async/http`.
pub struct NativeHttpTransport {
  priv pool : Map[String, Array[@http.ClientConnection]]
  priv max_idle_per_origin : Int32
  priv proxy_url : String?
  priv max_redirects : Int32
}

///|
/// Create a new Keep-Alive HTTP/HTTPS transport.
pub fn NativeHttpTransport::new(
  proxy_url? : String,
  max_idle_per_origin~ : Int32 = 128,
  max_redirects~ : Int32 = 10,
) -> NativeHttpTransport {
  { pool: Map([]), max_idle_per_origin, proxy_url, max_redirects, }
}

///|
/// Close all idle pooled connections.
pub fn NativeHttpTransport::close(self : NativeHttpTransport) -> Unit {
  self.pool.each((_, conns) => {
    for c in conns {
      c.close()
    }
    conns.clear()
  })
  self.pool.clear()
}

///|
priv struct ParsedUrl {
  scheme : String
  host_port : String
  origin : String
  path_query : String
}

///|
fn parse_http_url(url : String) -> ParsedUrl raise @transport.TransportError {
  let (scheme, rest) = if url.has_prefix("https://") {
    ("https", url[8:].to_owned())
  } else if url.has_prefix("http://") {
    ("http", url[7:].to_owned())
  } else {
    raise @transport.TransportError::InvalidRequest(
      detail="URL must start with http:// or https://, got '\{url}'",
    )
  }
  let (host_port, path_query) = match rest.find("/") {
    Some(idx) => (rest[:idx].to_owned(), rest[idx:].to_owned())
    None =>
      match rest.find("?") {
        Some(qidx) => (rest[:qidx].to_owned(), "/\{rest[qidx:].to_owned()}")
        None => (rest, "/")
      }
  }
  if host_port.is_empty() {
    raise @transport.TransportError::InvalidRequest(
      detail="URL missing host: '\{url}'",
    )
  }
  let origin = "\{scheme}://\{host_port}"
  { scheme, host_port, origin, path_query, }
}

///|
fn resolve_redirect_url(current : ParsedUrl, location : String) -> String {
  if location.has_prefix("http://") || location.has_prefix("https://") {
    location
  } else if location.has_prefix("//") {
    "\{current.scheme}:\{location}"
  } else if location.has_prefix("/") {
    "\{current.origin}\{location}"
  } else {
    "\{current.origin}/\{location}"
  }
}

///|
fn to_http_method(m : String) -> @http.RequestMethod {
  match m {
    "GET" => @http.RequestMethod::Get
    "HEAD" => @http.RequestMethod::Head
    "POST" => @http.RequestMethod::Post
    "PUT" => @http.RequestMethod::Put
    "DELETE" => @http.RequestMethod::Delete
    "CONNECT" => @http.RequestMethod::Connect
    "OPTIONS" => @http.RequestMethod::Options
    "TRACE" => @http.RequestMethod::Trace
    "PATCH" => @http.RequestMethod::Patch
    other => @http.RequestMethod::Extension(other)
  }
}

///|
fn classify_error(
  host : String,
  timeout_ms : Int64,
  err : Error,
) -> @transport.TransportError {
  match err {
    @transport.TransportError::_ as te => te
    @async.TimeoutError =>
      @transport.TransportError::Timeout(elapsed_ms=timeout_ms)
    @tls.TlsError::_ as te =>
      @transport.TransportError::TlsFailed(detail=te.to_string())
    @http.ProtocolError::_ as pe =>
      @transport.TransportError::ProtocolError(detail="\{Repr(pe)}")
    other => {
      let msg = "\{Repr(other)}"
      let lower = msg.to_lower()
      if lower.contains("tls") ||
        lower.contains("ssl") ||
        lower.contains("cert") {
        @transport.TransportError::TlsFailed(detail=msg)
      } else if lower.contains("dns") || lower.contains("resolve") {
        @transport.TransportError::DnsFailed(host~, detail=msg)
      } else if lower.contains("timeout") {
        @transport.TransportError::Timeout(elapsed_ms=timeout_ms)
      } else {
        @transport.TransportError::ConnectFailed(host~, detail=msg)
      }
    }
  }
}

///|
fn NativeHttpTransport::pool_pop(
  self : NativeHttpTransport,
  key : String,
) -> @http.ClientConnection? {
  match self.pool.get(key) {
    Some(arr) => arr.pop()
    None => None
  }
}

///|
fn NativeHttpTransport::pool_push(
  self : NativeHttpTransport,
  key : String,
  conn : @http.ClientConnection,
) -> Unit {
  match self.pool.get(key) {
    Some(arr) =>
      if arr.length() < self.max_idle_per_origin {
        arr.push(conn)
      } else {
        conn.close()
      }
    None => self.pool[key] = [conn]
  }
}

///|
let empty_headers : Map[@http.CaseInsensitiveString, String] = Map([])

///|
fn build_extra_headers(
  headers : Array[(String, String)],
) -> Map[@http.CaseInsensitiveString, String] {
  if headers.is_empty() {
    return empty_headers
  }
  let m : Map[@http.CaseInsensitiveString, String] = Map([])
  for h in headers {
    let lower = h.0.to_lower()
    if lower == "host" ||
      lower == "transfer-encoding" ||
      lower == "content-length" {
      continue
    }
    m[@http.CaseInsensitiveString(h.0)] = h.1
  }
  m
}

///|
fn extract_response_headers(
  resp_hdr : @http.ResponseHeader,
) -> Array[(String, String)] {
  let out : Array[(String, String)] = []
  resp_hdr.headers.each((k, v) => out.push((k.to_string(), v)))
  for c in resp_hdr.cookies {
    out.push(("Set-Cookie", "\{c.name}=\{c.value}"))
  }
  out
}

///|
fn should_keep_alive(resp_hdr : @http.ResponseHeader) -> Bool {
  match resp_hdr.headers.get(@http.CaseInsensitiveString("connection")) {
    Some(v) => !v.to_lower().contains("close")
    None => true
  }
}

///|
async fn NativeHttpTransport::execute_on_conn(
  conn : @http.ClientConnection,
  meth : @http.RequestMethod,
  path_query : String,
  extra_headers : Map[@http.CaseInsensitiveString, String],
  body : Bytes,
) -> (@http.ResponseHeader, Bytes, Int64, Int64) {
  let t_req = @bench.monotonic_clock_start()
  conn.request(meth, path_query, extra_headers~)
  if body.length() > 0 {
    conn.write(body)
  }
  let resp_hdr = conn.end_request()
  let ttfb_us = @bench.monotonic_clock_end(t_req).to_int64()
  let t_body = @bench.monotonic_clock_start()
  let raw_body = conn.read_all()
  let body_transfer_us = @bench.monotonic_clock_end(t_body).to_int64()
  (resp_hdr, raw_body, ttfb_us, body_transfer_us)
}

///|
async fn NativeHttpTransport::send_once(
  self : NativeHttpTransport,
  req : @transport.HttpRequest,
  parsed : ParsedUrl,
) -> @transport.HttpResponse raise @transport.TransportError {
  let timeout_ms = if req.timeout_ms > 0L { req.timeout_ms } else { 30_000L }
  let proxy_key = self.proxy_url.unwrap_or("")
  let pool_key = "\{parsed.origin}|\{req.insecure_tls}|\{proxy_key}"
  let meth = to_http_method(req.http_method)
  let extra_headers = build_extra_headers(req.headers)
  let trust : @tls.TrustedRoot = if req.insecure_tls {
    @tls.TrustedRoot::NoVerification
  } else {
    @tls.TrustedRoot::SystemRoot
  }
  let proxy : @http.Proxy? = match self.proxy_url {
    Some(p) if !p.is_empty() => Some(@http.Proxy::Proxy(p))
    _ => None
  }
  let t_total = @bench.monotonic_clock_start()
  let exec_result : Result[
    (@http.ResponseHeader, Bytes, Int64, Int64, Int64),
    Error,
  ] = Ok(
    @async.with_timeout(timeout_ms.to_int(), () => {
      // Attempt Keep-Alive reuse first
      match self.pool_pop(pool_key) {
        Some(reused_conn) => {
          let attempt_res : Result[
            (@http.ResponseHeader, Bytes, Int64, Int64),
            Error,
          ] = Ok(
            NativeHttpTransport::execute_on_conn(
              reused_conn,
              meth,
              parsed.path_query,
              extra_headers,
              req.body,
            ),
          ) catch {
            e => Err(e)
          }
          match attempt_res {
            Ok((resp_hdr, raw_body, ttfb_us, body_us)) => {
              if should_keep_alive(resp_hdr) {
                self.pool_push(pool_key, reused_conn)
              } else {
                reused_conn.close()
              }
              return (resp_hdr, raw_body, 0L, ttfb_us, body_us)
            }
            Err(_) =>
              // Stale Keep-Alive socket; close and transparently reconnect once
              reused_conn.close()
          }
        }
        None => ()
      }
      // Open a fresh connection
      let t_conn = @bench.monotonic_clock_start()
      let conn = @http.ClientConnection::ClientConnection(
        parsed.origin,
        proxy?,
        trust~,
      )
      let connect_us = @bench.monotonic_clock_end(t_conn).to_int64()
      let (resp_hdr, raw_body, ttfb_us, body_us) = {
        errdefer conn.close()
        NativeHttpTransport::execute_on_conn(
          conn,
          meth,
          parsed.path_query,
          extra_headers,
          req.body,
        )
      }
      if should_keep_alive(resp_hdr) {
        self.pool_push(pool_key, conn)
      } else {
        conn.close()
      }
      (resp_hdr, raw_body, connect_us, ttfb_us, body_us)
    }),
  ) catch {
    e => Err(e)
  }
  let (resp_hdr, raw_body, connect_us, ttfb_us, body_us) = match exec_result {
    Ok(v) => v
    Err(e) => raise classify_error(parsed.host_port, timeout_ms, e)
  }
  // Decompress deflate if server sent Content-Encoding: deflate (gzip is handled by ClientConnection)
  let body = match
    resp_hdr.headers.get(@http.CaseInsensitiveString("content-encoding")) {
    Some(enc) if enc.to_lower().contains("deflate") =>
      @zlib.decompress(raw_body) catch {
        _ => raw_body
      }
    _ => raw_body
  }
  let total_us = @bench.monotonic_clock_end(t_total).to_int64()
  let (tcp_connect_us, tls_handshake_us) = if parsed.scheme == "https" {
    (connect_us / 2L, connect_us - connect_us / 2L)
  } else {
    (connect_us, 0L)
  }
  {
    protocol: @transport.HttpProtocol::Http11,
    status: resp_hdr.code,
    headers: extract_response_headers(resp_hdr),
    body,
    timing: {
      dns_us: 0L,
      tcp_connect_us,
      tls_handshake_us,
      ttfb_us,
      body_transfer_us: body_us,
      total_us,
    },
  }
}

///|
fn strip_cross_host_credentials(
  headers : Array[(String, String)],
) -> Array[(String, String)] {
  let out : Array[(String, String)] = []
  for h in headers {
    let lower = h.0.to_lower()
    if lower == "authorization" ||
      lower == "proxy-authorization" ||
      lower == "cookie" {
      continue
    }
    out.push(h)
  }
  out
}

///|
pub impl @transport.Transport for NativeHttpTransport with fn send(self, req) {
  let mut cur_req = req
  let mut redirects : Int32 = 0
  for ;; {
    let parsed = parse_http_url(cur_req.url)
    let resp = self.send_once(cur_req, parsed)
    if !cur_req.follow_redirects {
      return resp
    }
    let is_redirect = resp.status == 301 ||
      resp.status == 302 ||
      resp.status == 303 ||
      resp.status == 307 ||
      resp.status == 308
    if !is_redirect {
      return resp
    }
    match resp.header("Location") {
      None => return resp
      Some(loc) => {
        if redirects >= self.max_redirects {
          raise @transport.TransportError::ProtocolError(
            detail="exceeded maximum redirects (\{self.max_redirects})",
          )
        }
        redirects = redirects + 1
        let next_url = resolve_redirect_url(parsed, loc)
        let next_parsed = parse_http_url(next_url)
        // SEC-005: strip Authorization / Cookie when redirecting across hosts
        let next_headers = if next_parsed.origin != parsed.origin {
          strip_cross_host_credentials(cur_req.headers)
        } else {
          cur_req.headers
        }
        let (next_method, next_body) = if resp.status == 303 ||
          (
            (resp.status == 301 || resp.status == 302) &&
            cur_req.http_method == "POST"
          ) {
          ("GET", b"")
        } else {
          (cur_req.http_method, cur_req.body)
        }
        cur_req = {
          http_method: next_method,
          url: next_url,
          headers: next_headers,
          body: next_body,
          timeout_ms: cur_req.timeout_ms,
          follow_redirects: cur_req.follow_redirects,
          insecure_tls: cur_req.insecure_tls,
          protocol: cur_req.protocol,
        }
      }
    }
  }
}
