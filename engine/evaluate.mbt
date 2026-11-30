///|
fn match_version(
  expected : @dsl.HttpVersionMatcher,
  actual : @transport.HttpProtocol,
) -> Bool {
  match expected {
    Any => true
    Http10 => false
    Http11 => actual == @transport.HttpProtocol::Http11
    Http2 => actual == @transport.HttpProtocol::Http2
    Http3 => actual == @transport.HttpProtocol::Http3
  }
}

///|
fn match_status(expected : @dsl.StatusMatcher, actual : Int32) -> Bool {
  match expected {
    Any => true
    Exact(code) => actual == code
    Class(digit) => actual / 100 == digit
  }
}

///|
fn query_display(q : @dsl.QueryExpr) -> String {
  match q {
    Status => "status"
    Duration => "duration"
    Header(s) => "header \"\{s}\""
    Cookie(s) => "cookie \"\{s}\""
    JsonPath(s) => "jsonpath \"\{s}\""
    XPath(s) => "xpath \"\{s}\""
    Css(s) =>
      match s.find("\u0000attr=") {
        Some(idx) => {
          let sel = s[:idx].to_owned()
          let attr = s[idx + 6:].to_owned()
          "css \"\{sel}\" attr \"\{attr}\""
        }
        None => "css \"\{s}\""
      }
    Regex(s) => "regex \"\{s}\""
    Body => "body"
    Bytes => "bytes"
    Sha256 => "sha256"
  }
}

///|
fn assert_value_display(v : @dsl.AssertValue) -> String {
  match v {
    Null => "null"
    Bool(b) => if b { "true" } else { "false" }
    Int(n) => n.to_string()
    Float(f) => f.to_string()
    Str(s) => "\"\{s}\""
  }
}

///|
fn value_display(v : Value?) -> String {
  match v {
    None => "<none>"
    Some(Null) => "null"
    Some(Bool(b)) => if b { "true" } else { "false" }
    Some(Int(n)) => n.to_string()
    Some(Float(f)) => f.to_string()
    Some(Str(s)) => "\"\{s}\""
    Some(Bytes(b)) => "<bytes(\{b.length()})>"
    Some(Json(j)) => j.stringify()
  }
}

///|
fn predicate_display(negated : Bool, p : @dsl.Predicate) -> String {
  let prefix = if negated { "not " } else { "" }
  match p {
    Equal(v) => "\{prefix}== \{assert_value_display(v)}"
    NotEqual(v) => "\{prefix}!= \{assert_value_display(v)}"
    GreaterThan(v) => "\{prefix}> \{assert_value_display(v)}"
    GreaterOrEqual(v) => "\{prefix}>= \{assert_value_display(v)}"
    LessThan(v) => "\{prefix}< \{assert_value_display(v)}"
    LessOrEqual(v) => "\{prefix}<= \{assert_value_display(v)}"
    StartsWith(s) => "\{prefix}startsWith \"\{s}\""
    EndsWith(s) => "\{prefix}endsWith \"\{s}\""
    Contains(s) => "\{prefix}contains \"\{s}\""
    Matches(s) => "\{prefix}matches \"\{s}\""
    Exists => "\{prefix}exists"
    IsEmpty => "\{prefix}isEmpty"
    IsString => "\{prefix}isString"
    IsNumber => "\{prefix}isNumber"
    IsBoolean => "\{prefix}isBoolean"
    IsCollection => "\{prefix}isCollection"
    IsObject => "\{prefix}isObject"
    CountEqual(n) => "\{prefix}count == \{n}"
    JsonSchema(s) => "\{prefix}jsonschema \"\{s}\""
  }
}

///|
fn response_is_html(response : @transport.HttpResponse) -> Bool {
  match response.header("Content-Type") {
    Some(ct) => ct.to_lower().contains("html")
    None => false
  }
}

///|
fn eval_query(
  query : @dsl.QueryExpr,
  response : @transport.HttpResponse,
  ctx : EvalContext,
  resp_cookies : Map[String, CookieRecord],
  cached_json : Ref[Json?],
  cached_xml : Ref[XmlNode?],
) -> Value? raise EvalError {
  match query {
    Status => Some(Int(response.status.to_int64()))
    Duration => Some(Int(response.timing.total_us / 1000L))
    Header(name) =>
      match response.header(name) {
        Some(v) => Some(Str(v))
        None => None
      }
    Cookie(spec) => eval_cookie_query(spec, resp_cookies, ctx)
    Body => {
      let text = response.body_text() catch {
        _ =>
          raise EvalError::InvalidBodyEncoding(
            detail="response body is not valid UTF-8",
          )
      }
      Some(Str(text))
    }
    Bytes => Some(Bytes(response.body))
    Sha256 => Some(Str(sha256_hex(response.body)))
    JsonPath(path) => {
      let parsed = match cached_json.val {
        Some(j) => j
        None => {
          let text = response.body_text() catch {
            _ =>
              raise EvalError::InvalidBodyEncoding(
                detail="response body is not valid UTF-8 for jsonpath",
              )
          }
          let j = @json.parse(text) catch {
            e =>
              raise EvalError::InvalidBodyEncoding(
                detail="response body is not valid JSON: \{e.to_string()}",
              )
          }
          cached_json.val = Some(j)
          j
        }
      }
      eval_jsonpath(parsed, path)
    }
    Regex(pat) => {
      let text = response.body_text() catch {
        _ =>
          raise EvalError::InvalidBodyEncoding(
            detail="response body is not valid UTF-8 for regex",
          )
      }
      match regex_capture(pat, text) {
        Some(s) => Some(Str(s))
        None => None
      }
    }
    XPath(expr) => {
      let is_html = response_is_html(response)
      let doc = match cached_xml.val {
        Some(d) => d
        None => {
          let text = response.body_text() catch {
            _ =>
              raise EvalError::InvalidBodyEncoding(
                detail="response body is not valid UTF-8 for xpath",
              )
          }
          let parsed = parse_xml_document(text, is_html)
          cached_xml.val = Some(parsed)
          parsed
        }
      }
      eval_xpath_raw(doc, expr, is_html)
    }
    Css(sel) => {
      let doc = match cached_xml.val {
        Some(d) => d
        None => {
          let text = response.body_text() catch {
            _ =>
              raise EvalError::InvalidBodyEncoding(
                detail="response body is not valid UTF-8 for css",
              )
          }
          let parsed = parse_xml_document(text, true)
          cached_xml.val = Some(parsed)
          parsed
        }
      }
      eval_css_query(doc, sel)
    }
  }
}

///|
fn value_as_number(v : Value) -> Double? {
  match v {
    Int(n) => Some(n.to_double())
    Float(f) => Some(f)
    _ => None
  }
}

///|
fn assert_val_as_number(v : @dsl.AssertValue) -> Double? {
  match v {
    Int(n) => Some(n.to_double())
    Float(f) => Some(f)
    _ => None
  }
}

///|
fn values_equal(actual : Value, expected : @dsl.AssertValue) -> Bool {
  match (actual, expected) {
    (Null, Null) => true
    (Bool(a), Bool(b)) => a == b
    (Int(a), Int(b)) => a == b
    (Float(a), Float(b)) => a == b
    (Int(a), Float(b)) => a.to_double() == b
    (Float(a), Int(b)) => a == b.to_double()
    (Str(a), Str(b)) => a == b
    _ => false
  }
}

///|
fn eval_predicate(
  actual : Value?,
  predicate : @dsl.Predicate,
  ctx : EvalContext,
) -> (Bool, String?) {
  match predicate {
    Exists => (actual is Some(_), None)
    IsEmpty =>
      match actual {
        Some(Str(s)) => (s.is_empty(), None)
        Some(Bytes(b)) => (b.is_empty(), None)
        Some(Json(Array(items))) => (items.is_empty(), None)
        Some(Json(Object(map))) => (map.is_empty(), None)
        _ => (false, None)
      }
    IsString => (actual is Some(Str(_)), None)
    IsNumber => (actual is Some(Int(_)) || actual is Some(Float(_)), None)
    IsBoolean => (actual is Some(Bool(_)), None)
    IsCollection =>
      match actual {
        Some(Json(Array(_))) | Some(Json(Object(_))) => (true, None)
        _ => (false, None)
      }
    IsObject =>
      match actual {
        Some(Json(Object(_))) => (true, None)
        _ => (false, None)
      }
    CountEqual(expected_n) =>
      match actual {
        Some(Json(Array(items))) => (items.length() == expected_n, None)
        Some(Json(Object(map))) => (map.length() == expected_n, None)
        Some(Str(s)) => (s.length() == expected_n, None)
        Some(Bytes(b)) => (b.length() == expected_n, None)
        _ => (false, None)
      }
    Equal(ev) =>
      match actual {
        Some(av) => (values_equal(av, ev), None)
        None => (false, None)
      }
    NotEqual(ev) =>
      match actual {
        Some(av) => (!values_equal(av, ev), None)
        None => (true, None)
      }
    GreaterThan(ev) =>
      match (actual.bind(value_as_number), assert_val_as_number(ev)) {
        (Some(a), Some(b)) => (a > b, None)
        _ => (false, None)
      }
    GreaterOrEqual(ev) =>
      match (actual.bind(value_as_number), assert_val_as_number(ev)) {
        (Some(a), Some(b)) => (a >= b, None)
        _ => (false, None)
      }
    LessThan(ev) =>
      match (actual.bind(value_as_number), assert_val_as_number(ev)) {
        (Some(a), Some(b)) => (a < b, None)
        _ => (false, None)
      }
    LessOrEqual(ev) =>
      match (actual.bind(value_as_number), assert_val_as_number(ev)) {
        (Some(a), Some(b)) => (a <= b, None)
        _ => (false, None)
      }
    StartsWith(prefix) =>
      match actual {
        Some(Str(s)) => (s.has_prefix(prefix), None)
        _ => (false, None)
      }
    EndsWith(suffix) =>
      match actual {
        Some(Str(s)) => (s.has_suffix(suffix), None)
        _ => (false, None)
      }
    Contains(sub) =>
      match actual {
        Some(Str(s)) => (s.contains(sub), None)
        Some(Json(Array(items))) => {
          let mut found = false
          for item in items {
            if json_to_value(item) == Str(sub) {
              found = true
              break
            }
          }
          (found, None)
        }
        _ => (false, None)
      }
    Matches(pat) =>
      match actual {
        Some(Str(s)) => (regex_matches(pat, s), None)
        _ => (false, None)
      }
    JsonSchema(schema_ref) => {
      let target_json : Json = match actual {
        Some(Json(j)) => j
        Some(Str(s)) =>
          @json.parse(s) catch {
            e =>
              return (
                false,
                Some("response is not valid JSON: \{e.to_string()}"),
              )
          }
        _ =>
          return (false, Some("expected JSON value for jsonschema assertion"))
      }
      let schema_raw : String = if schema_ref.trim().has_prefix("{") {
        schema_ref
      } else {
        match ctx.vars.get("__schema:\{schema_ref}") {
          Some(Str(s)) => s
          Some(Bytes(b)) => @utf8.decode_lossy(b)
          _ =>
            return (
              false,
              Some("jsonschema '\{schema_ref}' was not preloaded into context"),
            )
        }
      }
      let schema_json = @json.parse(schema_raw) catch {
        e =>
          return (
            false,
            Some("invalid JSON schema '\{schema_ref}': \{e.to_string()}"),
          )
      }
      match validate_json_schema(schema_json, target_json) {
        Ok(_) => (true, None)
        Err(detail) => (false, Some("jsonschema violation: \{detail}"))
      }
    }
  }
}

///|
/// Evaluate response status matcher, extract `[Captures]`, and run `[Asserts]`.
pub fn evaluate_entry(
  entry : @dsl.Entry,
  response : @transport.HttpResponse,
  ctx : EvalContext,
  run_asserts~ : Bool = true,
) -> EntryEvaluation raise EvalError {
  // Persist Set-Cookie headers with full attributes (Path/Domain/Secure/HttpOnly/Max-Age)
  let resp_cookies = apply_response_cookies(response.headers, ctx)
  let captures : Map[String, Value] = Map([])
  let asserts : Array[AssertOutcome] = []
  match entry.response {
    None =>
      {
        entry_index: entry.index,
        status_matched: true,
        captures,
        asserts,
        passed: true,
      }
    Some(resp_spec) => {
      let version_ok = match_version(resp_spec.version, response.protocol)
      let status_ok = match_status(resp_spec.status, response.status)
      let status_matched = version_ok && status_ok
      let cached_json : Ref[Json?] = Ref(None)
      let cached_xml : Ref[XmlNode?] = Ref(None)
      // Always evaluate captures (even during bench so multi-step VUs can chain!)
      for cap in resp_spec.captures {
        let extracted = eval_query(
          cap.query,
          response,
          ctx,
          resp_cookies,
          cached_json,
          cached_xml,
        )
        match extracted {
          Some(v) => {
            captures[cap.name] = v
            ctx.vars[cap.name] = v
          }
          None =>
            raise EvalError::CaptureNotFound(
              name=cap.name,
              detail="query \{query_display(cap.query)} returned no value",
            )
        }
      }
      let mut all_asserts_passed = true
      if run_asserts {
        for a in resp_spec.asserts {
          let actual = eval_query(
            a.query,
            response,
            ctx,
            resp_cookies,
            cached_json,
            cached_xml,
          )
          let (raw_pass, detail_opt) = eval_predicate(actual, a.predicate, ctx)
          let passed = if a.negated { !raw_pass } else { raw_pass }
          if !passed {
            all_asserts_passed = false
          }
          let qd = query_display(a.query)
          let ed = predicate_display(a.negated, a.predicate)
          let ad = value_display(actual)
          let msg : String? = if passed {
            None
          } else {
            match detail_opt {
              Some(d) => Some(d)
              None => Some("assertion failed: \{qd} expected \{ed}, got \{ad}")
            }
          }
          asserts.push({
            passed,
            query_display: qd,
            expected_display: ed,
            actual_display: ad,
            message: msg,
            span: a.span,
          })
        }
      }
      {
        entry_index: entry.index,
        status_matched,
        captures,
        asserts,
        passed: status_matched && all_asserts_passed,
      }
    }
  }
}
