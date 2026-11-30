///|
fn extract_set_cookies(
  headers : Array[(String, String)],
) -> Map[String, String] {
  let out : Map[String, String] = Map([])
  for h in headers {
    if h.0.to_lower() == "set-cookie" {
      let first_part = match h.1.find(";") {
        Some(idx) => h.1[:idx].trim().to_owned()
        None => h.1.trim().to_owned()
      }
      match first_part.find("=") {
        Some(eq_idx) => {
          let k = first_part[:eq_idx].trim().to_owned()
          let v = first_part[eq_idx + 1:].trim().to_owned()
          if !k.is_empty() {
            out[k] = v
          }
        }
        None => ()
      }
    }
  }
  out
}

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
    Css(s) => "css \"\{s}\""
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
    IsString => "\{prefix}isString"
    IsNumber => "\{prefix}isNumber"
    IsCollection => "\{prefix}isCollection"
    CountEqual(n) => "\{prefix}count == \{n}"
    JsonSchema(s) => "\{prefix}jsonschema \"\{s}\""
  }
}

///|
fn eval_query(
  query : @dsl.QueryExpr,
  response : @transport.HttpResponse,
  ctx : EvalContext,
  resp_cookies : Map[String, String],
  cached_json : Ref[Json?],
) -> Value? raise EvalError {
  match query {
    Status => Some(Int(response.status.to_int64()))
    Duration => Some(Int(response.timing.total_us / 1000L))
    Header(name) =>
      match response.header(name) {
        Some(v) => Some(Str(v))
        None => None
      }
    Cookie(name) =>
      match resp_cookies.get(name) {
        Some(v) => Some(Str(v))
        None =>
          match ctx.cookies.get(name) {
            Some(v) => Some(Str(v))
            None => None
          }
      }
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
    XPath(_) | Css(_) | Regex(_) => None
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
/// Lightweight regex matcher supporting `^`, `$`, `.`, `*`, `+`, `?`, `[a-z0-9...]`, `\d`, `\w`, `\s`.
fn regex_match_class(pat : String, pi : Int32, ch : UInt16) -> (Bool, Int32) {
  let plen = pat.length()
  let mut i = pi + 1
  let negate = if i < plen && pat[i] == 94 {
    // '^'
    i = i + 1
    true
  } else {
    false
  }
  let mut matched = false
  while i < plen && pat[i] != 93 {
    // ']'
    let lo = pat[i]
    if i + 2 < plen && pat[i + 1] == 45 && pat[i + 2] != 93 {
      // range a-z
      let hi = pat[i + 2]
      if ch >= lo && ch <= hi {
        matched = true
      }
      i = i + 3
    } else {
      if ch == lo {
        matched = true
      }
      i = i + 1
    }
  }
  let next_i = if i < plen && pat[i] == 93 { i + 1 } else { i }
  (if negate { !matched } else { matched }, next_i)
}

///|
fn regex_match_atom(pat : String, pi : Int32, ch : UInt16) -> (Bool, Int32) {
  let c = pat[pi]
  if c == 46 {
    // '.'
    (ch != 10, pi + 1)
  } else if c == 91 {
    // '['
    regex_match_class(pat, pi, ch)
  } else if c == 92 && pi + 1 < pat.length() {
    let esc = pat[pi + 1]
    let ok = match esc {
      100 => ch >= 48 && ch <= 57 // \d
      119 =>
        (ch >= 48 && ch <= 57) ||
        (ch >= 65 && ch <= 90) ||
        (ch >= 97 && ch <= 122) ||
        ch == 95 // \w
      115 => ch == 32 || ch == 9 || ch == 10 || ch == 13 // \s
      _ => ch == esc
    }
    (ok, pi + 2)
  } else {
    (ch == c, pi + 1)
  }
}

///|
fn regex_atom_end(pat : String, pi : Int32) -> Int32 {
  let plen = pat.length()
  let c = pat[pi]
  if c == 91 {
    let mut i = pi + 1
    while i < plen && pat[i] != 93 {
      i = i + 1
    }
    if i < plen {
      i + 1
    } else {
      i
    }
  } else if c == 92 && pi + 1 < plen {
    pi + 2
  } else {
    pi + 1
  }
}

///|
fn regex_match_here(
  pat : String,
  pi : Int32,
  text : String,
  ti : Int32,
) -> Bool {
  let plen = pat.length()
  let tlen = text.length()
  if pi >= plen {
    return true
  }
  if pat[pi] == 36 && pi + 1 == plen {
    // '$'
    return ti == tlen
  }
  let atom_end = regex_atom_end(pat, pi)
  if atom_end < plen {
    let quant = pat[atom_end]
    if quant == 42 || quant == 43 || quant == 63 {
      // '*', '+', '?'
      let min_rep : Int32 = if quant == 43 { 1 } else { 0 }
      let max_rep : Int32 = if quant == 63 { 1 } else { tlen - ti }
      let mut count : Int32 = 0
      let mut cur_ti = ti
      while count < max_rep && cur_ti < tlen {
        let (ok, _) = regex_match_atom(pat, pi, text[cur_ti])
        if !ok {
          break
        }
        cur_ti = cur_ti + 1
        count = count + 1
      }
      // Greedy backtrack from count down to min_rep
      let mut k = count
      while k >= min_rep {
        if regex_match_here(pat, atom_end + 1, text, ti + k) {
          return true
        }
        k = k - 1
      }
      return false
    }
  }
  if ti >= tlen {
    return false
  }
  let (ok, next_pi) = regex_match_atom(pat, pi, text[ti])
  ok && regex_match_here(pat, next_pi, text, ti + 1)
}

///|
fn regex_matches(pattern : String, text : String) -> Bool {
  if pattern.is_empty() {
    return true
  }
  if pattern[0] == 94 {
    // '^' anchored at start
    return regex_match_here(pattern, 1, text, 0)
  }
  for start in 0..<=text.length() {
    if regex_match_here(pattern, 0, text, start) {
      return true
    }
  }
  false
}

///|
fn eval_predicate(actual : Value?, predicate : @dsl.Predicate) -> Bool {
  match predicate {
    Exists => actual is Some(_)
    IsString => actual is Some(Str(_))
    IsNumber => actual is Some(Int(_)) || actual is Some(Float(_))
    IsCollection =>
      match actual {
        Some(Json(Array(_))) | Some(Json(Object(_))) => true
        _ => false
      }
    CountEqual(expected_n) =>
      match actual {
        Some(Json(Array(items))) => items.length() == expected_n
        Some(Json(Object(map))) => map.length() == expected_n
        Some(Str(s)) => s.length() == expected_n
        Some(Bytes(b)) => b.length() == expected_n
        _ => false
      }
    Equal(ev) =>
      match actual {
        Some(av) => values_equal(av, ev)
        None => false
      }
    NotEqual(ev) =>
      match actual {
        Some(av) => !values_equal(av, ev)
        None => true
      }
    GreaterThan(ev) =>
      match (actual.bind(value_as_number), assert_val_as_number(ev)) {
        (Some(a), Some(b)) => a > b
        _ => false
      }
    GreaterOrEqual(ev) =>
      match (actual.bind(value_as_number), assert_val_as_number(ev)) {
        (Some(a), Some(b)) => a >= b
        _ => false
      }
    LessThan(ev) =>
      match (actual.bind(value_as_number), assert_val_as_number(ev)) {
        (Some(a), Some(b)) => a < b
        _ => false
      }
    LessOrEqual(ev) =>
      match (actual.bind(value_as_number), assert_val_as_number(ev)) {
        (Some(a), Some(b)) => a <= b
        _ => false
      }
    StartsWith(prefix) =>
      match actual {
        Some(Str(s)) => s.has_prefix(prefix)
        _ => false
      }
    EndsWith(suffix) =>
      match actual {
        Some(Str(s)) => s.has_suffix(suffix)
        _ => false
      }
    Contains(sub) =>
      match actual {
        Some(Str(s)) => s.contains(sub)
        Some(Json(Array(items))) => {
          let mut found = false
          for item in items {
            if json_to_value(item) == Str(sub) {
              found = true
              break
            }
          }
          found
        }
        _ => false
      }
    Matches(pat) =>
      match actual {
        Some(Str(s)) => regex_matches(pat, s)
        _ => false
      }
    JsonSchema(_) =>
      // Basic M1 validity check: body must be valid JSON (full schema validation in M2)
      match actual {
        Some(Str(s)) => @json.valid(s)
        Some(Json(_)) => true
        _ => false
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
  // Always persist Set-Cookie headers into context cookie jar
  let resp_cookies = extract_set_cookies(response.headers)
  resp_cookies.each((k, v) => ctx.cookies[k] = v)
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
      // Always evaluate captures (even during bench so multi-step VUs can chain!)
      for cap in resp_spec.captures {
        let extracted = eval_query(
          cap.query,
          response,
          ctx,
          resp_cookies,
          cached_json,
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
          )
          let raw_pass = eval_predicate(actual, a.predicate)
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
            Some("assertion failed: \{qd} expected \{ed}, got \{ad}")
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
