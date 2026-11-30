///|
fn host_backend_name() -> String {
  "js"
}

///|
extern "js" fn js_write_stdout(text : String) -> Unit =
  #| (text) => {
  #|   const h = globalThis.__moontideHost;
  #|   if (h && h.writeStdout) h.writeStdout(text);
  #|   else if (typeof process !== "undefined" && process.stdout) process.stdout.write(text);
  #|   else console.log(text);
  #| }

///|
extern "js" fn js_write_stderr(text : String) -> Unit =
  #| (text) => {
  #|   const h = globalThis.__moontideHost;
  #|   if (h && h.writeStderr) h.writeStderr(text);
  #|   else if (typeof process !== "undefined" && process.stderr) process.stderr.write(text);
  #|   else console.error(text);
  #| }

///|
extern "js" fn js_read_text(path : String) -> FixedArray[String] =
  #| (path) => {
  #|   try {
  #|     const h = globalThis.__moontideHost;
  #|     if (!h || !h.readText) return ["err", "host filesystem unavailable"];
  #|     return ["ok", String(h.readText(path))];
  #|   } catch (e) {
  #|     return ["err", String(e && e.message ? e.message : e)];
  #|   }
  #| }

///|
extern "js" fn js_read_binary_b64(path : String) -> FixedArray[String] =
  #| (path) => {
  #|   try {
  #|     const h = globalThis.__moontideHost;
  #|     if (!h || !h.readBinary) return ["err", "host filesystem unavailable"];
  #|     const buf = h.readBinary(path);
  #|     let bin = "";
  #|     for (let i = 0; i < buf.length; i++) bin += String.fromCharCode(buf[i]);
  #|     return ["ok", bin];
  #|   } catch (e) {
  #|     return ["err", String(e && e.message ? e.message : e)];
  #|   }
  #| }

///|
extern "js" fn js_write_text(path : String, content : String) -> String =
  #| (path, content) => {
  #|   try {
  #|     const h = globalThis.__moontideHost;
  #|     if (!h || !h.writeText) return "host filesystem unavailable";
  #|     h.writeText(path, content);
  #|     return "";
  #|   } catch (e) {
  #|     return String(e && e.message ? e.message : e);
  #|   }
  #| }

///|
extern "js" fn js_get_env(name : String) -> FixedArray[String] =
  #| (name) => {
  #|   const h = globalThis.__moontideHost;
  #|   if (h && h.getEnv) {
  #|     const v = h.getEnv(name);
  #|     return v === undefined || v === null ? [] : [String(v)];
  #|   }
  #|   if (typeof process !== "undefined" && process.env && process.env[name] !== undefined) {
  #|     return [String(process.env[name])];
  #|   }
  #|   return [];
  #| }

///|
extern "js" fn js_current_dir() -> String =
  #| () => {
  #|   const h = globalThis.__moontideHost;
  #|   if (h && h.cwd) return String(h.cwd());
  #|   if (typeof process !== "undefined" && process.cwd) return process.cwd();
  #|   return ".";
  #| }

///|
#warnings("-unused_async")
async fn host_write_stdout(text : String) -> Unit {
  js_write_stdout(text)
}

///|
#warnings("-unused_async")
async fn host_write_stderr(text : String) -> Unit {
  js_write_stderr(text)
}

///|
#warnings("-unused_async")
async fn host_read_text(path : String) -> Result[String, String] {
  let pair = js_read_text(path)
  if pair[0] == "ok" {
    Ok(pair[1])
  } else {
    Err(pair[1])
  }
}

///|
#warnings("-unused_async")
async fn host_read_binary(path : String) -> Result[Bytes, String] {
  let pair = js_read_binary_b64(path)
  if pair[0] == "ok" {
    let raw = pair[1]
    let arr = FixedArray::make(raw.length(), b'\x00')
    for i in 0..<raw.length() {
      arr[i] = (raw[i].to_int() & 0xFF).to_byte()
    }
    Ok(Bytes::from_array(arr))
  } else {
    Err(pair[1])
  }
}

///|
#warnings("-unused_async")
async fn host_write_text(
  path : String,
  content : String,
) -> Result[Unit, String] {
  let err = js_write_text(path, content)
  if err.is_empty() {
    Ok(())
  } else {
    Err(err)
  }
}

///|
fn host_get_env(name : String) -> String? {
  let arr = js_get_env(name)
  if arr.length() > 0 {
    Some(arr[0])
  } else {
    None
  }
}

///|
fn host_current_dir() -> String {
  js_current_dir()
}

///|
#external
priv type JsFetchResult

///|
extern "js" fn js_fetch_once(
  url : String,
  http_method : String,
  header_keys : FixedArray[String],
  header_vals : FixedArray[String],
  body_bytes : Bytes,
  timeout_ms : Int32,
) -> @js_async.Promise[JsFetchResult] =
  #| async (url, method, keys, vals, bodyBytes, timeoutMs) => {
  #|   const headers = new Headers();
  #|   for (let i = 0; i < keys.length; i++) {
  #|     headers.append(keys[i], vals[i]);
  #|   }
  #|   const init = { method, headers, redirect: "manual" };
  #|   if (bodyBytes && bodyBytes.length > 0 && method !== "GET" && method !== "HEAD") {
  #|     init.body = bodyBytes;
  #|   }
  #|   if (timeoutMs > 0 && typeof AbortSignal !== "undefined" && AbortSignal.timeout) {
  #|     init.signal = AbortSignal.timeout(timeoutMs);
  #|   }
  #|   try {
  #|     const resp = await fetch(url, init);
  #|     const ab = await resp.arrayBuffer();
  #|     const u8 = new Uint8Array(ab);
  #|     const outKeys = [];
  #|     const outVals = [];
  #|     for (const [k, v] of resp.headers.entries()) {
  #|       if (k.toLowerCase() !== "set-cookie") {
  #|         outKeys.push(k);
  #|         outVals.push(v);
  #|       }
  #|     }
  #|     if (typeof resp.headers.getSetCookie === "function") {
  #|       for (const sc of resp.headers.getSetCookie()) {
  #|         outKeys.push("Set-Cookie");
  #|         outVals.push(sc);
  #|       }
  #|     } else {
  #|       const sc = resp.headers.get("set-cookie");
  #|       if (sc) {
  #|         outKeys.push("Set-Cookie");
  #|         outVals.push(sc);
  #|       }
  #|     }
  #|     return { ok: true, status: resp.status, keys: outKeys, vals: outVals, body: u8, errKind: "", errMsg: "" };
  #|   } catch (e) {
  #|     const name = e && e.name ? String(e.name) : "";
  #|     const msg = e && e.message ? String(e.message) : String(e);
  #|     const errKind = (name === "TimeoutError" || name === "AbortError" || msg.toLowerCase().includes("timeout"))
  #|       ? "timeout"
  #|       : "connect";
  #|     return { ok: false, status: 0, keys: [], vals: [], body: new Uint8Array(0), errKind, errMsg: msg };
  #|   }
  #| }

///|
extern "js" fn js_fetch_ok(r : JsFetchResult) -> Bool =
  #| (r) => Boolean(r.ok)

///|
extern "js" fn js_fetch_status(r : JsFetchResult) -> Int32 =
  #| (r) => r.status | 0

///|
extern "js" fn js_fetch_keys(r : JsFetchResult) -> FixedArray[String] =
  #| (r) => r.keys

///|
extern "js" fn js_fetch_vals(r : JsFetchResult) -> FixedArray[String] =
  #| (r) => r.vals

///|
extern "js" fn js_fetch_body(r : JsFetchResult) -> Bytes =
  #| (r) => r.body

///|
extern "js" fn js_fetch_err_kind(r : JsFetchResult) -> String =
  #| (r) => r.errKind

///|
extern "js" fn js_fetch_err_msg(r : JsFetchResult) -> String =
  #| (r) => r.errMsg

///|
priv struct JsCliTransport {
  max_redirects : Int32
}

///|
fn js_url_origin(url : String) -> (String, String) {
  let (scheme, rest) = if url.has_prefix("https://") {
    ("https", url[8:].to_owned())
  } else if url.has_prefix("http://") {
    ("http", url[7:].to_owned())
  } else {
    ("http", url)
  }
  let host_port = match rest.find("/") {
    Some(idx) => rest[:idx].to_owned()
    None =>
      match rest.find("?") {
        Some(q) => rest[:q].to_owned()
        None => rest
      }
  }
  (scheme, "\{scheme}://\{host_port}")
}

///|
fn js_resolve_redirect(cur_url : String, location : String) -> String {
  let (scheme, origin) = js_url_origin(cur_url)
  if location.has_prefix("http://") || location.has_prefix("https://") {
    location
  } else if location.has_prefix("//") {
    "\{scheme}:\{location}"
  } else if location.has_prefix("/") {
    "\{origin}\{location}"
  } else {
    "\{origin}/\{location}"
  }
}

///|
fn js_strip_credentials(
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
impl @transport.Transport for JsCliTransport with fn send(self, req) {
  let mut cur_req = req
  let mut redirects : Int32 = 0
  for ;; {
    if !cur_req.url.has_prefix("http://") && !cur_req.url.has_prefix("https://") {
      raise @transport.TransportError::InvalidRequest(
        detail="URL must start with http:// or https://, got '\{cur_req.url}'",
      )
    }
    let h_len = cur_req.headers.length()
    let keys = FixedArray::make(h_len, "")
    let vals = FixedArray::make(h_len, "")
    for i in 0..<h_len {
      keys[i] = cur_req.headers[i].0
      vals[i] = cur_req.headers[i].1
    }
    let timeout_ms = if cur_req.timeout_ms > 0L {
      cur_req.timeout_ms
    } else {
      30_000L
    }
    let t0 = @bench.monotonic_clock_start()
    let promise = js_fetch_once(
      cur_req.url,
      cur_req.http_method,
      keys,
      vals,
      cur_req.body,
      timeout_ms.to_int(),
    )
    let raw = promise.wait() catch {
      e =>
        raise @transport.TransportError::ConnectFailed(
          host=cur_req.url,
          detail="\{Repr(e)}",
        )
    }
    let total_us = @bench.monotonic_clock_end(t0).to_int64()
    if !js_fetch_ok(raw) {
      if js_fetch_err_kind(raw) == "timeout" {
        raise @transport.TransportError::Timeout(elapsed_ms=timeout_ms)
      }
      raise @transport.TransportError::ConnectFailed(
        host=cur_req.url,
        detail=js_fetch_err_msg(raw),
      )
    }
    let rkeys = js_fetch_keys(raw)
    let rvals = js_fetch_vals(raw)
    let out_hdrs : Array[(String, String)] = []
    for i in 0..<rkeys.length() {
      out_hdrs.push((rkeys[i], rvals[i]))
    }
    let resp : @transport.HttpResponse = {
      protocol: @transport.HttpProtocol::Http11,
      status: js_fetch_status(raw),
      headers: out_hdrs,
      body: js_fetch_body(raw),
      timing: {
        dns_us: 0L,
        tcp_connect_us: 0L,
        tls_handshake_us: 0L,
        ttfb_us: total_us,
        body_transfer_us: 0L,
        total_us,
      },
    }
    if !cur_req.follow_redirects {
      return resp
    }
    let is_redir = resp.status == 301 ||
      resp.status == 302 ||
      resp.status == 303 ||
      resp.status == 307 ||
      resp.status == 308
    if !is_redir {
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
        let next_url = js_resolve_redirect(cur_req.url, loc)
        let (_, cur_origin) = js_url_origin(cur_req.url)
        let (_, next_origin) = js_url_origin(next_url)
        let next_headers = if next_origin != cur_origin {
          js_strip_credentials(cur_req.headers)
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

///|
extern "js" fn js_is_tty() -> Bool =
  #| () => {
  #|   return Boolean(typeof process !== "undefined" && process.stdout && process.stdout.isTTY && process.stdin && process.stdin.isTTY);
  #| }

///|
fn host_is_tty() -> Bool {
  js_is_tty()
}

///|
fn host_create_transport(
  proxy_url : String?,
  max_idle : Int32,
) -> (&@transport.Transport, () -> Unit) {
  ignore(proxy_url)
  ignore(max_idle)
  let t : JsCliTransport = { max_redirects: 10, }
  (t as &@transport.Transport, () => ())
}

///|
async fn host_run_bench(
  doc : @dsl.TideDocument,
  transport : &@transport.Transport,
  opts : @runner.BenchRunOptions,
  use_tui : Bool,
) -> @reporter.BenchReport noraise {
  ignore(use_tui)
  @runner.run_bench_document(doc, transport, opts)
}
