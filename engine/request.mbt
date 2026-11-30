///|
fn http_method_name(m : @dsl.HttpMethod) -> String {
  match m {
    Get => "GET"
    Head => "HEAD"
    Post => "POST"
    Put => "PUT"
    Delete => "DELETE"
    Connect => "CONNECT"
    Options => "OPTIONS"
    Trace => "TRACE"
    Patch => "PATCH"
    Custom(s) => s
  }
}

///|
fn has_header_ci(headers : Array[(String, String)], name : String) -> Bool {
  let target = name.to_lower()
  for h in headers {
    if h.0.to_lower() == target {
      return true
    }
  }
  false
}

///|
/// Render a parsed `RequestSpec` into a concrete `HttpRequest` using `ctx` and `hooks`.
pub fn build_http_request(
  spec : @dsl.RequestSpec,
  ctx : EvalContext,
  hooks : DynamicHooks,
) -> @transport.HttpRequest raise EvalError {
  let mut url = render_template(spec.url, ctx, hooks)
  if !spec.query_params.is_empty() {
    let qbuf = StringBuilder()
    qbuf.write_string(url)
    let mut sep = if url.contains("?") { "&" } else { "?" }
    for kv in spec.query_params {
      let k = render_template(kv.key, ctx, hooks)
      let v = render_template(kv.value, ctx, hooks)
      qbuf.write_string(sep)
      qbuf.write_string(@percent.encode(k))
      qbuf.write_char('=')
      qbuf.write_string(@percent.encode(v))
      sep = "&"
    }
    url = qbuf.to_string()
  }
  let headers : Array[(String, String)] = []
  let explicit_cookies : Array[String] = []
  for kv in spec.headers {
    let val = render_template(kv.value, ctx, hooks)
    if kv.key == "X-Moontide-BasicAuth" {
      let encoded = @base64.encode(@utf8.encode(val))
      headers.push(("Authorization", "Basic \{encoded}"))
    } else if kv.key.to_lower() == "cookie" {
      explicit_cookies.push(val)
    } else {
      headers.push((kv.key, val))
    }
  }
  // Merge cookie jar + explicit Cookie headers
  if !ctx.cookies.is_empty() || !explicit_cookies.is_empty() {
    let cookie_parts : Array[String] = []
    ctx.cookies.each((k, v) => cookie_parts.push("\{k}=\{v}"))
    for c in explicit_cookies {
      cookie_parts.push(c)
    }
    headers.push(("Cookie", cookie_parts.join("; ")))
  }
  let body : Bytes = match spec.body {
    Empty => b""
    Text(t) => @utf8.encode(render_template(t, ctx, hooks))
    Json(j) => {
      if !has_header_ci(headers, "Content-Type") {
        headers.push(("Content-Type", "application/json"))
      }
      @utf8.encode(render_template(j, ctx, hooks))
    }
    Form(kvs) => {
      if !has_header_ci(headers, "Content-Type") {
        headers.push(("Content-Type", "application/x-www-form-urlencoded"))
      }
      let fbuf = StringBuilder()
      for i, kv in kvs {
        if i > 0 {
          fbuf.write_char('&')
        }
        let k = render_template(kv.key, ctx, hooks)
        let v = render_template(kv.value, ctx, hooks)
        fbuf.write_string(@percent.encode(k))
        fbuf.write_char('=')
        fbuf.write_string(@percent.encode(v))
      }
      @utf8.encode(fbuf.to_string())
    }
    FileRef(path) => {
      let key = "__file:\{path}"
      match ctx.vars.get(key) {
        Some(Bytes(b)) => b
        Some(Str(s)) => @utf8.encode(s)
        _ =>
          raise EvalError::InvalidBodyEncoding(
            detail="file body '\{path}' was not preloaded into context",
          )
      }
    }
  }
  {
    http_method: http_method_name(spec.http_method),
    url,
    headers,
    body,
    timeout_ms: spec.options.timeout_ms.unwrap_or(30_000L),
    follow_redirects: spec.options.location.unwrap_or(false),
    insecure_tls: spec.options.insecure.unwrap_or(false),
    protocol: @transport.HttpProtocol::Http11,
  }
}
