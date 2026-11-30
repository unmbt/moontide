///|
fn format_method(m : HttpMethod) -> String {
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
fn format_version(v : HttpVersionMatcher) -> String {
  match v {
    Any => "HTTP"
    Http10 => "HTTP/1.0"
    Http11 => "HTTP/1.1"
    Http2 => "HTTP/2"
    Http3 => "HTTP/3"
  }
}

///|
fn format_status(s : StatusMatcher) -> String {
  match s {
    Any => "*"
    Exact(code) => code.to_string()
    Class(d) => "\{d}xx"
  }
}

///|
fn escape_quoted(s : String) -> String {
  let buf = StringBuilder()
  buf.write_char('"')
  for i in 0..<s.length() {
    match s[i] {
      34 => buf.write_string("\\\"")
      92 => buf.write_string("\\\\")
      10 => buf.write_string("\\n")
      13 => buf.write_string("\\r")
      9 => buf.write_string("\\t")
      c => buf.write_char(c.to_int().unsafe_to_char())
    }
  }
  buf.write_char('"')
  buf.to_string()
}

///|
fn format_query(q : QueryExpr) -> String {
  match q {
    Status => "status"
    Duration => "duration"
    Header(s) => "header \{escape_quoted(s)}"
    Cookie(s) => "cookie \{escape_quoted(s)}"
    JsonPath(s) => "jsonpath \{escape_quoted(s)}"
    XPath(s) => "xpath \{escape_quoted(s)}"
    Css(s) =>
      match s.find("\u0000attr=") {
        Some(idx) => {
          let sel = s[:idx].to_owned()
          let attr = s[idx + 6:].to_owned()
          "css \{escape_quoted(sel)} attr \{escape_quoted(attr)}"
        }
        None => "css \{escape_quoted(s)}"
      }
    Regex(s) => "regex \{escape_quoted(s)}"
    Body => "body"
    Bytes => "bytes"
    Sha256 => "sha256"
  }
}

///|
fn format_assert_value(v : AssertValue) -> String {
  match v {
    Null => "null"
    Bool(b) => if b { "true" } else { "false" }
    Int(n) => n.to_string()
    Float(f) => f.to_string()
    Str(s) => escape_quoted(s)
  }
}

///|
fn format_assert(a : AssertSpec) -> String {
  let neg = if a.negated { "not " } else { "" }
  match a.predicate {
    CountEqual(n) => "\{format_query(a.query)} count \{neg}== \{n}"
    Equal(v) => "\{format_query(a.query)} \{neg}== \{format_assert_value(v)}"
    NotEqual(v) => "\{format_query(a.query)} \{neg}!= \{format_assert_value(v)}"
    GreaterThan(v) =>
      "\{format_query(a.query)} \{neg}> \{format_assert_value(v)}"
    GreaterOrEqual(v) =>
      "\{format_query(a.query)} \{neg}>= \{format_assert_value(v)}"
    LessThan(v) => "\{format_query(a.query)} \{neg}< \{format_assert_value(v)}"
    LessOrEqual(v) =>
      "\{format_query(a.query)} \{neg}<= \{format_assert_value(v)}"
    StartsWith(s) =>
      "\{format_query(a.query)} \{neg}startsWith \{escape_quoted(s)}"
    EndsWith(s) => "\{format_query(a.query)} \{neg}endsWith \{escape_quoted(s)}"
    Contains(s) => "\{format_query(a.query)} \{neg}contains \{escape_quoted(s)}"
    Matches(s) => "\{format_query(a.query)} \{neg}matches \{escape_quoted(s)}"
    Exists => "\{format_query(a.query)} \{neg}exists"
    IsEmpty => "\{format_query(a.query)} \{neg}isEmpty"
    IsString => "\{format_query(a.query)} \{neg}isString"
    IsNumber => "\{format_query(a.query)} \{neg}isNumber"
    IsBoolean => "\{format_query(a.query)} \{neg}isBoolean"
    IsCollection => "\{format_query(a.query)} \{neg}isCollection"
    IsObject => "\{format_query(a.query)} \{neg}isObject"
    JsonSchema(path) => "jsonschema \{escape_quoted(path)}"
  }
}

///|
fn format_duration_ms(ms : Int64) -> String {
  if ms > 0L && ms % 60_000L == 0L {
    "\{ms / 60_000L}m"
  } else if ms > 0L && ms % 1_000L == 0L {
    "\{ms / 1_000L}s"
  } else {
    "\{ms}ms"
  }
}

///|
fn format_threshold_op(op : ThresholdOp) -> String {
  match op {
    Lt => "<"
    Lte => "<="
    Gt => ">"
    Gte => ">="
  }
}

///|
fn has_any_options(opts : EntryOptions) -> Bool {
  opts.name is Some(_) ||
  opts.timeout_ms is Some(_) ||
  opts.delay_ms is Some(_) ||
  opts.retry is Some(_) ||
  opts.retry_interval_ms is Some(_) ||
  opts.location is Some(_) ||
  opts.insecure is Some(_)
}

///|
/// Format a `TideDocument` into canonical `.tide` text (idempotent).
pub fn format_document(doc : TideDocument) -> String {
  let buf = StringBuilder()
  for idx, entry in doc.entries {
    if idx > 0 {
      buf.write_char('\n')
    }
    let req = entry.request
    buf.write_string("\{format_method(req.http_method)} \{req.url}\n")
    for h in req.headers {
      buf.write_string("\{h.key}: \{h.value}\n")
    }
    if !req.query_params.is_empty() {
      buf.write_string("[QueryStringParams]\n")
      for q in req.query_params {
        buf.write_string("\{q.key}: \{q.value}\n")
      }
    }
    if has_any_options(req.options) {
      buf.write_string("[Options]\n")
      match req.options.name {
        Some(n) => buf.write_string("name: \{n}\n")
        None => ()
      }
      match req.options.timeout_ms {
        Some(ms) => buf.write_string("timeout: \{format_duration_ms(ms)}\n")
        None => ()
      }
      match req.options.delay_ms {
        Some(ms) => buf.write_string("delay: \{format_duration_ms(ms)}\n")
        None => ()
      }
      match req.options.retry {
        Some(r) => buf.write_string("retry: \{r}\n")
        None => ()
      }
      match req.options.retry_interval_ms {
        Some(ms) =>
          buf.write_string("retry-interval: \{format_duration_ms(ms)}\n")
        None => ()
      }
      match req.options.location {
        Some(b) => buf.write_string("location: \{b}\n")
        None => ()
      }
      match req.options.insecure {
        Some(b) => buf.write_string("insecure: \{b}\n")
        None => ()
      }
    }
    match req.body {
      Empty => ()
      Form(kvs) => {
        buf.write_string("[FormParams]\n")
        for kv in kvs {
          buf.write_string("\{kv.key}: \{kv.value}\n")
        }
      }
      Json(raw) => buf.write_string("\{raw}\n")
      Text(raw) => buf.write_string("```\n\{raw}\n```\n")
      FileRef(path) => buf.write_string("file,\{path};\n")
      Multipart(kvs) => {
        buf.write_string("[MultipartFormData]\n")
        for kv in kvs {
          buf.write_string("\{kv.key}: \{kv.value}\n")
        }
      }
      Base64(data) => buf.write_string("base64,\{data};\n")
      Hex(data) => buf.write_string("hex,\{data};\n")
    }
    match entry.response {
      None => ()
      Some(resp) => {
        buf.write_string(
          "\{format_version(resp.version)} \{format_status(resp.status)}\n",
        )
        if !resp.captures.is_empty() {
          buf.write_string("[Captures]\n")
          for c in resp.captures {
            buf.write_string("\{c.name}: \{format_query(c.query)}\n")
          }
        }
        if !resp.asserts.is_empty() {
          buf.write_string("[Asserts]\n")
          for a in resp.asserts {
            buf.write_string("\{format_assert(a)}\n")
          }
        }
      }
    }
  }
  match doc.bench {
    None => ()
    Some(b) => {
      if !doc.entries.is_empty() {
        buf.write_char('\n')
      }
      buf.write_string("[Bench]\n")
      match b.concurrency {
        Some(c) => buf.write_string("concurrency: \{c}\n")
        None => ()
      }
      match b.duration_ms {
        Some(ms) => buf.write_string("duration: \{format_duration_ms(ms)}\n")
        None => ()
      }
      match b.requests {
        Some(r) => buf.write_string("requests: \{r}\n")
        None => ()
      }
      match b.rate_per_sec {
        Some(r) => buf.write_string("rate: \{r}/s\n")
        None => ()
      }
      match b.warmup_ms {
        Some(ms) => buf.write_string("warmup: \{format_duration_ms(ms)}\n")
        None => ()
      }
      match b.workers {
        Some(w) => buf.write_string("workers: \{w}\n")
        None => ()
      }
      match b.assert_enabled {
        Some(a) => buf.write_string("assert: \{a}\n")
        None => ()
      }
      if !b.thresholds.is_empty() {
        buf.write_string("thresholds:\n")
        for rule in b.thresholds {
          buf.write_string(
            "  \{rule.metric} \{format_threshold_op(rule.op)} \{rule.value}\{rule.unit}\n",
          )
        }
      }
    }
  }
  buf.to_string()
}
