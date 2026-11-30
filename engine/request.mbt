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
fn path_basename(path : String) -> String {
  let mut last_sep : Int32 = -1
  for i in 0..<path.length() {
    if path[i] == 47 || path[i] == 92 {
      last_sep = i
    }
  }
  if last_sep >= 0 && last_sep + 1 < path.length() {
    path[last_sep + 1:].to_owned()
  } else {
    path
  }
}

///|
fn guess_mime_type(filename : String) -> String {
  let lower = filename.to_lower()
  if lower.has_suffix(".json") {
    "application/json"
  } else if lower.has_suffix(".txt") {
    "text/plain"
  } else if lower.has_suffix(".html") || lower.has_suffix(".htm") {
    "text/html"
  } else if lower.has_suffix(".xml") {
    "application/xml"
  } else if lower.has_suffix(".csv") {
    "text/csv"
  } else if lower.has_suffix(".pdf") {
    "application/pdf"
  } else if lower.has_suffix(".png") {
    "image/png"
  } else if lower.has_suffix(".jpg") || lower.has_suffix(".jpeg") {
    "image/jpeg"
  } else if lower.has_suffix(".gif") {
    "image/gif"
  } else if lower.has_suffix(".svg") {
    "image/svg+xml"
  } else if lower.has_suffix(".zip") {
    "application/zip"
  } else {
    "application/octet-stream"
  }
}

///|
fn decode_hex_bytes(raw : String) -> Bytes raise EvalError {
  let cleaned = StringBuilder()
  for i in 0..<raw.length() {
    let c = raw[i]
    if c == 32 || c == 9 || c == 10 || c == 13 {
      continue
    }
    cleaned.write_char(c.to_int().unsafe_to_char())
  }
  let s = cleaned.to_string()
  if s.length() % 2 != 0 {
    raise EvalError::InvalidBodyEncoding(
      detail="hex body must have an even number of hex digits",
    )
  }
  fn hex_val(c : UInt16) -> Int32? {
    if c >= 48 && c <= 57 {
      Some(c.to_int() - 48)
    } else if c >= 65 && c <= 70 {
      Some(c.to_int() - 55)
    } else if c >= 97 && c <= 102 {
      Some(c.to_int() - 87)
    } else {
      None
    }
  }
  let out = FixedArray::make(s.length() / 2, b'\x00')
  let mut idx : Int32 = 0
  while idx < s.length() {
    match (hex_val(s[idx]), hex_val(s[idx + 1])) {
      (Some(hi), Some(lo)) => out[idx / 2] = ((hi << 4) | lo).to_byte()
      _ =>
        raise EvalError::InvalidBodyEncoding(
          detail="invalid hex character in hex body",
        )
    }
    idx = idx + 2
  }
  Bytes::from_array(out)
}

///|
fn push_bytes(dst : Array[Byte], src : Bytes) -> Unit {
  for i in 0..<src.length() {
    dst.push(src[i])
  }
}

///|
fn push_str_utf8(dst : Array[Byte], s : String) -> Unit {
  push_bytes(dst, @utf8.encode(s))
}

///|
fn build_multipart_body(
  kvs : Array[@dsl.KeyValue],
  ctx : EvalContext,
  hooks : DynamicHooks,
) -> (String, Bytes) raise EvalError {
  let nonce = (hooks.next_u64)()
  let boundary = "----MoontideBoundary\{nonce}"
  let out : Array[Byte] = []
  for kv in kvs {
    let field_name = render_template(kv.key, ctx, hooks)
    push_str_utf8(out, "--\{boundary}\r\n")
    match @dsl.parse_multipart_file_ref(kv.value) {
      Some((rel_path, explicit_ct)) => {
        let resolved_path = render_template(rel_path, ctx, hooks)
        let file_bytes : Bytes = match ctx.vars.get("__file:\{resolved_path}") {
          Some(Bytes(b)) => b
          Some(Str(s)) => @utf8.encode(s)
          _ =>
            raise EvalError::InvalidBodyEncoding(
              detail="multipart file '\{resolved_path}' was not preloaded into context",
            )
        }
        let fname = path_basename(resolved_path)
        let ct = match explicit_ct {
          Some(c) => render_template(c, ctx, hooks)
          None => guess_mime_type(fname)
        }
        push_str_utf8(
          out,
          "Content-Disposition: form-data; name=\"\{field_name}\"; filename=\"\{fname}\"\r\n",
        )
        push_str_utf8(out, "Content-Type: \{ct}\r\n\r\n")
        push_bytes(out, file_bytes)
        push_str_utf8(out, "\r\n")
      }
      None => {
        let field_val = render_template(kv.value, ctx, hooks)
        push_str_utf8(
          out,
          "Content-Disposition: form-data; name=\"\{field_name}\"\r\n\r\n",
        )
        push_str_utf8(out, field_val)
        push_str_utf8(out, "\r\n")
      }
    }
  }
  push_str_utf8(out, "--\{boundary}--\r\n")
  let fixed = FixedArray::make(out.length(), b'\x00')
  for i in 0..<out.length() {
    fixed[i] = out[i]
  }
  ("multipart/form-data; boundary=\{boundary}", Bytes::from_array(fixed))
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
  let explicit_cookie_names : Map[String, Bool] = Map([])
  for kv in spec.headers {
    let val = render_template(kv.value, ctx, hooks)
    if kv.key == "X-Moontide-BasicAuth" {
      let encoded = @base64.encode(@utf8.encode(val))
      headers.push(("Authorization", "Basic \{encoded}"))
    } else if kv.key.to_lower() == "cookie" {
      explicit_cookies.push(val)
      for seg in val.split(";") {
        let pair = seg.trim().to_owned()
        match pair.find("=") {
          Some(eq) => explicit_cookie_names[pair[:eq].trim().to_owned()] = true
          None => ()
        }
      }
    } else {
      headers.push((kv.key, val))
    }
  }
  // Merge URL-matching cookie jar entries + explicit Cookie headers (explicit overrides jar)
  let cookie_parts : Array[String] = []
  ctx.cookies.each((k, v) => {
    if explicit_cookie_names.contains(k) {
      return
    }
    let allowed = match ctx.vars.get("__cookie_meta:\{k}") {
      Some(Json(j)) =>
        match cookie_record_from_json(j) {
          Some(rec) => cookie_matches_url(rec, url)
          None => true
        }
      _ => true
    }
    if allowed {
      cookie_parts.push("\{k}=\{v}")
    }
  })
  for c in explicit_cookies {
    cookie_parts.push(c)
  }
  if !cookie_parts.is_empty() {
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
    Multipart(kvs) => {
      let (ct, payload) = build_multipart_body(kvs, ctx, hooks)
      if !has_header_ci(headers, "Content-Type") {
        headers.push(("Content-Type", ct))
      }
      payload
    }
    Base64(raw) =>
      @base64.decode(raw, ignore_whitespace=true) catch {
        _ =>
          raise EvalError::InvalidBodyEncoding(
            detail="invalid base64 body literal",
          )
      }
    Hex(raw) => decode_hex_bytes(raw)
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
