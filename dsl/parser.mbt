///|
/// Parse a duration string like `250ms`, `30s`, `2m`, `1h`, `500us`, or bare integer ms.
pub fn parse_duration_ms(raw : String) -> Int64? {
  let s = raw.trim().to_owned()
  if s.is_empty() {
    return None
  }
  if s.has_suffix("ms") {
    let num_s = s[:s.length() - 2].trim()
    let v : Double = @string.parse_double(num_s) catch { _ => return None }
    Some(v.to_int64())
  } else if s.has_suffix("us") {
    let num_s = s[:s.length() - 2].trim()
    let v : Double = @string.parse_double(num_s) catch { _ => return None }
    Some((v / 1000.0).to_int64())
  } else if s.has_suffix("s") {
    let num_s = s[:s.length() - 1].trim()
    let v : Double = @string.parse_double(num_s) catch { _ => return None }
    Some((v * 1000.0).to_int64())
  } else if s.has_suffix("m") {
    let num_s = s[:s.length() - 1].trim()
    let v : Double = @string.parse_double(num_s) catch { _ => return None }
    Some((v * 60_000.0).to_int64())
  } else if s.has_suffix("h") {
    let num_s = s[:s.length() - 1].trim()
    let v : Double = @string.parse_double(num_s) catch { _ => return None }
    Some((v * 3_600_000.0).to_int64())
  } else {
    let v : Int64 = @string.parse_int64(s) catch { _ => return None }
    Some(v)
  }
}

///|
fn parse_count_int64(raw : String) -> Int64? {
  let s = raw.trim().to_owned()
  if s.is_empty() {
    return None
  }
  if s.has_suffix("k") || s.has_suffix("K") {
    let num_s = s[:s.length() - 1].trim()
    let v : Double = @string.parse_double(num_s) catch { _ => return None }
    Some((v * 1000.0).to_int64())
  } else if s.has_suffix("m") || s.has_suffix("M") {
    let num_s = s[:s.length() - 1].trim()
    let v : Double = @string.parse_double(num_s) catch { _ => return None }
    Some((v * 1_000_000.0).to_int64())
  } else {
    let v : Int64 = @string.parse_int64(s) catch { _ => return None }
    Some(v)
  }
}

///|
/// Parse a rate string like `500`, `500/s`, `30000/m`, or `100.5/s` into requests per second.
pub fn parse_rate_per_sec(raw : String) -> Double? {
  let s = raw.trim().to_owned()
  if s.is_empty() {
    return None
  }
  if s.has_suffix("/s") {
    let num_s = s[:s.length() - 2].trim()
    let v : Double = @string.parse_double(num_s) catch { _ => return None }
    Some(v)
  } else if s.has_suffix("/m") {
    let num_s = s[:s.length() - 2].trim()
    let v : Double = @string.parse_double(num_s) catch { _ => return None }
    Some(v / 60.0)
  } else {
    let v : Double = @string.parse_double(s) catch { _ => return None }
    Some(v)
  }
}

///|
fn parse_http_method(
  word : String,
  span : SourceSpan,
) -> HttpMethod raise ParseError {
  match word {
    "GET" => Get
    "HEAD" => Head
    "POST" => Post
    "PUT" => Put
    "DELETE" => Delete
    "CONNECT" => Connect
    "OPTIONS" => Options
    "TRACE" => Trace
    "PATCH" => Patch
    _ => {
      if word.is_empty() {
        raise ParseError::UnexpectedToken(message="expected HTTP method", span~)
      }
      for i in 0..<word.length() {
        let c = word[i]
        if !is_ascii_upper(c) && c != 45 && c != 95 {
          raise ParseError::UnexpectedToken(
            message="invalid HTTP method '\{word}'",
            span~,
          )
        }
      }
      Custom(word)
    }
  }
}

///|
fn parse_kv_line(cur : Cursor) -> KeyValue raise ParseError {
  ignore(cur.skip_hspaces())
  let start = cur.save()
  let key_start = cur.offset
  while cur.peek() is Some(c) && !is_eol_char(c) && c != 58 {
    ignore(cur.advance())
  }
  let key = cur.src[key_start:cur.offset].trim().to_owned()
  if cur.peek() != Some(58) || key.is_empty() {
    raise ParseError::UnexpectedToken(
      message="expected 'key: value' pair",
      span=cur.span_from(start),
    )
  }
  ignore(cur.advance()) // ':'
  ignore(cur.skip_hspaces())
  let value = cur.read_unquoted_value()
  { key, value, span: cur.span_from(start), }
}

///|
fn parse_json_body(cur : Cursor) -> String raise ParseError {
  let start = cur.save()
  let open_ch : UInt16 = match cur.peek() {
    Some(123) => 123 // '{'
    Some(91) => 91 // '['
    _ =>
      raise ParseError::UnexpectedToken(
        message="expected '{' or '[' for JSON body",
        span=cur.current_span(),
      )
  }
  let close_ch : UInt16 = if open_ch == 123 { 125 } else { 93 }
  let body_start = cur.offset
  let mut depth : Int32 = 0
  let mut in_string = false
  let mut escaped = false
  while !cur.is_eof() {
    let c = match cur.advance() {
      Some(ch) => ch
      None => break
    }
    if in_string {
      if escaped {
        escaped = false
      } else if c == 92 {
        escaped = true
      } else if c == 34 {
        in_string = false
      }
    } else if c == 34 {
      in_string = true
    } else if c == open_ch {
      depth = depth + 1
    } else if c == close_ch {
      depth = depth - 1
      if depth == 0 {
        let raw = cur.src[body_start:cur.offset].to_owned()
        cur.skip_line_trivia()
        return raw
      }
    }
  }
  raise ParseError::UnexpectedEof(
    expected="closing JSON delimiter",
    span=cur.span_from(start),
  )
}

///|
fn parse_multiline_body(cur : Cursor) -> String raise ParseError {
  let start = cur.save()
  if !cur.consume_str("```") {
    raise ParseError::UnexpectedToken(
      message="expected '```' multiline body",
      span=cur.current_span(),
    )
  }
  // Skip optional language hint to end of opening fence line
  ignore(cur.read_raw_line())
  let buf = StringBuilder()
  let mut first = true
  while !cur.is_eof() {
    let line_saved = cur.save()
    ignore(cur.skip_hspaces())
    if cur.starts_with("```") {
      ignore(cur.consume_str("```"))
      cur.skip_line_trivia()
      return buf.to_string()
    }
    cur.restore(line_saved)
    let line = cur.read_raw_line()
    if !first {
      buf.write_char('\n')
    }
    first = false
    buf.write_string(line)
  }
  raise ParseError::UnexpectedEof(
    expected="closing '```'",
    span=cur.span_from(start),
  )
}

///|
fn parse_file_ref_body(cur : Cursor) -> String raise ParseError {
  let start = cur.save()
  ignore(cur.consume_str("file,"))
  let path_start = cur.offset
  while cur.peek() is Some(c) && !is_eol_char(c) && c != 59 {
    // ';'
    ignore(cur.advance())
  }
  let path = cur.src[path_start:cur.offset].trim().to_owned()
  if cur.peek() != Some(59) || path.is_empty() {
    raise ParseError::UnexpectedToken(
      message="expected 'file,<path>;'",
      span=cur.span_from(start),
    )
  }
  ignore(cur.advance()) // ';'
  cur.skip_line_trivia()
  path
}

///|
fn parse_prefixed_semicolon_body(
  cur : Cursor,
  prefix : String,
) -> String raise ParseError {
  let start = cur.save()
  ignore(cur.consume_str(prefix))
  let payload_start = cur.offset
  while cur.peek() is Some(c) && !is_eol_char(c) && c != 59 {
    // ';'
    ignore(cur.advance())
  }
  let payload = cur.src[payload_start:cur.offset].trim().to_owned()
  if cur.peek() != Some(59) {
    raise ParseError::UnexpectedToken(
      message="expected '\{prefix}<data>;'",
      span=cur.span_from(start),
    )
  }
  ignore(cur.advance()) // ';'
  cur.skip_line_trivia()
  payload
}

///|
fn parse_query_expr(cur : Cursor) -> QueryExpr raise ParseError {
  ignore(cur.skip_hspaces())
  let start = cur.save()
  let kw = cur.read_word()
  match kw {
    "status" => Status
    "duration" => Duration
    "body" => Body
    "bytes" => Bytes
    "sha256" => Sha256
    "header" => {
      ignore(cur.skip_hspaces())
      Header(cur.read_quoted_string())
    }
    "cookie" => {
      ignore(cur.skip_hspaces())
      Cookie(cur.read_quoted_string())
    }
    "jsonpath" => {
      ignore(cur.skip_hspaces())
      JsonPath(cur.read_quoted_string())
    }
    "xpath" => {
      ignore(cur.skip_hspaces())
      XPath(cur.read_quoted_string())
    }
    "css" => {
      ignore(cur.skip_hspaces())
      let selector = cur.read_quoted_string()
      // Optional `attr "<name>"` modifier (e.g. `css "meta[name=csrf]" attr "content"`)
      let saved = cur.save()
      ignore(cur.skip_hspaces())
      if cur.consume_str("attr") {
        match cur.peek() {
          Some(32) | Some(9) => {
            ignore(cur.skip_hspaces())
            let attr_name = cur.read_quoted_string()
            Css("\{selector}\u0000attr=\{attr_name}")
          }
          _ => {
            cur.restore(saved)
            Css(selector)
          }
        }
      } else {
        cur.restore(saved)
        Css(selector)
      }
    }
    "regex" => {
      ignore(cur.skip_hspaces())
      Regex(cur.read_regex_or_quoted_string())
    }
    _ =>
      raise ParseError::UnexpectedToken(
        message="unknown query expression '\{kw}'",
        span=cur.span_from(start),
      )
  }
}

///|
fn parse_assert_value(cur : Cursor) -> AssertValue raise ParseError {
  ignore(cur.skip_hspaces())
  let start = cur.save()
  match cur.peek() {
    None | Some(10) | Some(13) =>
      raise ParseError::UnexpectedToken(
        message="expected assertion value",
        span=cur.current_span(),
      )
    Some(34) => Str(cur.read_quoted_string())
    _ => {
      let tok_start = cur.offset
      while cur.peek() is Some(c) && !is_hspace(c) && !is_eol_char(c) && c != 35 {
        ignore(cur.advance())
      }
      let tok = cur.src[tok_start:cur.offset].to_owned()
      match tok {
        "null" => Null
        "true" => Bool(true)
        "false" => Bool(false)
        _ =>
          if tok.contains(".") {
            let f : Double = @string.parse_double(tok) catch {
              _ =>
                raise ParseError::UnexpectedToken(
                  message="invalid number literal '\{tok}'",
                  span=cur.span_from(start),
                )
            }
            Float(f)
          } else {
            let n : Int64 = @string.parse_int64(tok) catch {
              _ =>
                raise ParseError::UnexpectedToken(
                  message="invalid literal '\{tok}'",
                  span=cur.span_from(start),
                )
            }
            Int(n)
          }
      }
    }
  }
}

///|
fn parse_assert_line(cur : Cursor) -> AssertSpec raise ParseError {
  ignore(cur.skip_hspaces())
  let start = cur.save()
  // Special shorthand: `jsonschema "path"` (as in examples/checkout.tide)
  if cur.starts_with("jsonschema") &&
    (cur.peek_at(10) is Some(32) || cur.peek_at(10) is Some(9)) {
    ignore(cur.consume_str("jsonschema"))
    ignore(cur.skip_hspaces())
    let schema_path = cur.read_quoted_string()
    cur.skip_line_trivia()
    return {
      query: Body,
      negated: false,
      predicate: JsonSchema(schema_path),
      span: cur.span_from(start),
    }
  }
  let query = parse_query_expr(cur)
  ignore(cur.skip_hspaces())
  // Optional `count` filter: `jsonpath "$.items" count == 3`
  let has_count_filter = {
    let saved = cur.save()
    if cur.consume_str("count") {
      match cur.peek() {
        Some(32) | Some(9) => true
        _ => {
          cur.restore(saved)
          false
        }
      }
    } else {
      false
    }
  }
  ignore(cur.skip_hspaces())
  // Optional `not` modifier
  let negated = {
    let saved = cur.save()
    if cur.consume_str("not") {
      match cur.peek() {
        Some(32) | Some(9) => true
        _ => {
          cur.restore(saved)
          false
        }
      }
    } else {
      false
    }
  }
  ignore(cur.skip_hspaces())
  let pred_start = cur.save()
  let predicate : Predicate = if has_count_filter {
    if !cur.consume_str("==") {
      raise ParseError::UnexpectedToken(
        message="expected '==' after 'count' filter",
        span=cur.span_from(pred_start),
      )
    }
    match parse_assert_value(cur) {
      Int(n) => CountEqual(n.to_int())
      _ =>
        raise ParseError::UnexpectedToken(
          message="expected integer after 'count =='",
          span=cur.span_from(pred_start),
        )
    }
  } else if cur.consume_str("==") {
    Equal(parse_assert_value(cur))
  } else if cur.consume_str("!=") {
    NotEqual(parse_assert_value(cur))
  } else if cur.consume_str(">=") {
    GreaterOrEqual(parse_assert_value(cur))
  } else if cur.consume_str(">") {
    GreaterThan(parse_assert_value(cur))
  } else if cur.consume_str("<=") {
    LessOrEqual(parse_assert_value(cur))
  } else if cur.consume_str("<") {
    LessThan(parse_assert_value(cur))
  } else {
    let pword = cur.read_word()
    match pword {
      "startsWith" => {
        ignore(cur.skip_hspaces())
        StartsWith(cur.read_quoted_string())
      }
      "endsWith" => {
        ignore(cur.skip_hspaces())
        EndsWith(cur.read_quoted_string())
      }
      "contains" | "includes" => {
        ignore(cur.skip_hspaces())
        Contains(cur.read_quoted_string())
      }
      "matches" => {
        ignore(cur.skip_hspaces())
        Matches(cur.read_regex_or_quoted_string())
      }
      "exists" => Exists
      "isEmpty" => IsEmpty
      "isString" => IsString
      "isNumber" | "isInteger" | "isFloat" => IsNumber
      "isBoolean" => IsBoolean
      "isCollection" => IsCollection
      "isObject" => IsObject
      "jsonschema" => {
        ignore(cur.skip_hspaces())
        JsonSchema(cur.read_quoted_string())
      }
      _ =>
        raise ParseError::UnexpectedToken(
          message="unknown assertion predicate '\{pword}'",
          span=cur.span_from(pred_start),
        )
    }
  }
  cur.skip_line_trivia()
  { query, negated, predicate, span: cur.span_from(start), }
}

///|
/// Parse a single threshold rule expression like `p99 < 250ms` or `error_rate < 0.1%`.
pub fn parse_threshold_rule(
  expr : String,
  file~ : String = "<cli>",
) -> ThresholdRule raise ParseError {
  let cur = Cursor::new(expr, file)
  parse_threshold_rule_from_cursor(cur)
}

///|
fn parse_threshold_rule_from_cursor(
  cur : Cursor,
) -> ThresholdRule raise ParseError {
  ignore(cur.skip_hspaces())
  let start = cur.save()
  let metric_start = cur.offset
  while cur.peek() is Some(c) &&
        (is_ascii_alnum(c) || c == 95 || c == 46 || c == 45) {
    ignore(cur.advance())
  }
  let metric = cur.src[metric_start:cur.offset].to_owned()
  if metric.is_empty() {
    raise ParseError::InvalidThreshold(
      detail="missing metric name in threshold rule",
      span=cur.span_from(start),
    )
  }
  ignore(cur.skip_hspaces())
  let op : ThresholdOp = if cur.consume_str("<=") {
    Lte
  } else if cur.consume_str("<") {
    Lt
  } else if cur.consume_str(">=") {
    Gte
  } else if cur.consume_str(">") {
    Gt
  } else {
    raise ParseError::InvalidThreshold(
      detail="expected comparison operator (<, <=, >, >=) after '\{metric}'",
      span=cur.span_from(start),
    )
  }
  ignore(cur.skip_hspaces())
  let val_start = cur.offset
  while cur.peek() is Some(c) &&
        (is_ascii_digit(c) || c == 46 || c == 45 || c == 43) {
    ignore(cur.advance())
  }
  let num_str = cur.src[val_start:cur.offset].to_owned()
  if num_str.is_empty() {
    raise ParseError::InvalidThreshold(
      detail="missing numeric threshold value after operator",
      span=cur.span_from(start),
    )
  }
  let value : Double = @string.parse_double(num_str) catch {
    _ =>
      raise ParseError::InvalidThreshold(
        detail="invalid numeric value '\{num_str}'",
        span=cur.span_from(start),
      )
  }
  let unit_start = cur.offset
  while cur.peek() is Some(c) && (is_ascii_alpha(c) || c == 37) {
    // letters or '%'
    ignore(cur.advance())
  }
  let unit = cur.src[unit_start:cur.offset].to_owned()
  match unit {
    "" | "us" | "ms" | "s" | "%" => ()
    _ =>
      raise ParseError::InvalidThreshold(
        detail="unsupported threshold unit '\{unit}'",
        span=cur.span_from(start),
      )
  }
  let span = cur.span_from(start)
  cur.skip_line_trivia()
  { metric, op, value, unit, span, }
}

///|
fn parse_bench_section(cur : Cursor) -> BenchConfig raise ParseError {
  let mut concurrency : Int32? = None
  let mut duration_ms : Int64? = None
  let mut requests : Int64? = None
  let mut rate_per_sec : Double? = None
  let mut warmup_ms : Int64? = None
  let mut workers : Int32? = None
  let mut assert_enabled : Bool? = None
  let thresholds : Array[ThresholdRule] = []
  for ;; {
    cur.skip_trivia()
    if cur.is_eof() {
      break
    }
    match cur.peek_section_header() {
      Some(_) => break
      None => ()
    }
    let kv = parse_kv_line(cur)
    match kv.key {
      "concurrency" => {
        let v : Int32 = @string.parse_int(kv.value) catch {
          _ =>
            raise ParseError::UnexpectedToken(
              message="invalid concurrency '\{kv.value}'",
              span=kv.span,
            )
        }
        concurrency = Some(v)
      }
      "duration" =>
        match parse_duration_ms(kv.value) {
          Some(ms) => duration_ms = Some(ms)
          None =>
            raise ParseError::UnexpectedToken(
              message="invalid duration '\{kv.value}'",
              span=kv.span,
            )
        }
      "requests" =>
        match parse_count_int64(kv.value) {
          Some(n) => requests = Some(n)
          None =>
            raise ParseError::UnexpectedToken(
              message="invalid requests '\{kv.value}'",
              span=kv.span,
            )
        }
      "rate" =>
        match parse_rate_per_sec(kv.value) {
          Some(r) => rate_per_sec = Some(r)
          None =>
            raise ParseError::UnexpectedToken(
              message="invalid rate '\{kv.value}'",
              span=kv.span,
            )
        }
      "warmup" =>
        match parse_duration_ms(kv.value) {
          Some(ms) => warmup_ms = Some(ms)
          None =>
            raise ParseError::UnexpectedToken(
              message="invalid warmup duration '\{kv.value}'",
              span=kv.span,
            )
        }
      "workers" => {
        let w : Int32 = @string.parse_int(kv.value) catch {
          _ =>
            raise ParseError::UnexpectedToken(
              message="invalid workers '\{kv.value}'",
              span=kv.span,
            )
        }
        workers = Some(w)
      }
      "assert" =>
        match kv.value {
          "true" => assert_enabled = Some(true)
          "false" => assert_enabled = Some(false)
          _ =>
            raise ParseError::UnexpectedToken(
              message="invalid boolean '\{kv.value}' for assert",
              span=kv.span,
            )
        }
      "thresholds" =>
        // Read indented threshold rules until next section or unindented key: value or EOF
        for ;; {
          cur.skip_trivia()
          if cur.is_eof() {
            break
          }
          if cur.peek_section_header() is Some(_) {
            break
          }
          // Stop if line is an unindented key: value (another Bench field)
          let saved = cur.save()
          let indent = cur.skip_hspaces()
          let is_kv = cur.peek_is_key_value_line()
          cur.restore(saved)
          if indent == 0 && is_kv {
            break
          }
          thresholds.push(parse_threshold_rule_from_cursor(cur))
        }
      _ =>
        raise ParseError::UnexpectedToken(
          message="unknown [Bench] option '\{kv.key}'",
          span=kv.span,
        )
    }
  }
  {
    concurrency,
    duration_ms,
    requests,
    rate_per_sec,
    warmup_ms,
    workers,
    assert_enabled,
    thresholds,
  }
}

///|
fn parse_entry(cur : Cursor, index : Int32) -> Entry raise ParseError {
  cur.skip_trivia()
  let entry_start = cur.save()
  let req_start = cur.save()
  ignore(cur.skip_hspaces())
  let method_start = cur.save()
  let m_start = cur.offset
  while cur.peek() is Some(c) && (is_ascii_alpha(c) || c == 45 || c == 95) {
    ignore(cur.advance())
  }
  let method_word = cur.src[m_start:cur.offset].to_owned()
  let http_method = parse_http_method(method_word, cur.span_from(method_start))
  if cur.skip_hspaces() == 0 {
    raise ParseError::UnexpectedToken(
      message="expected whitespace and URL after HTTP method '\{method_word}'",
      span=cur.current_span(),
    )
  }
  let url = cur.read_unquoted_value()
  if url.is_empty() {
    raise ParseError::UnexpectedToken(
      message="expected request URL after HTTP method '\{method_word}'",
      span=cur.span_from(req_start),
    )
  }
  // Request headers
  let headers : Array[KeyValue] = []
  for ;; {
    cur.skip_trivia()
    if cur.is_eof() ||
      cur.peek_section_header() is Some(_) ||
      cur.peek_is_response_line() ||
      cur.peek_is_request_line() {
      break
    }
    if cur.peek_is_key_value_line() {
      headers.push(parse_kv_line(cur))
    } else {
      break
    }
  }
  // Request sections
  let query_params : Array[KeyValue] = []
  let form_params : Array[KeyValue] = []
  let multipart_params : Array[KeyValue] = []
  let mut has_form = false
  let mut has_multipart = false
  let mut opt_name : String? = None
  let mut opt_timeout_ms : Int64? = None
  let mut opt_delay_ms : Int64? = None
  let mut opt_retry : Int32? = None
  let mut opt_retry_interval_ms : Int64? = None
  let mut opt_location : Bool? = None
  let mut opt_insecure : Bool? = None
  let seen_req_sections : Array[String] = []
  for ;; {
    cur.skip_trivia()
    if cur.is_eof() {
      break
    }
    match cur.peek_section_header() {
      None => break
      Some((sec_name, sec_span)) => {
        if sec_name == "Bench" {
          // Global [Bench] belongs to document level
          break
        }
        // Normalize section names
        let canonical = match sec_name {
          "Query" | "QueryStringParams" => "QueryStringParams"
          "Form" | "FormParams" => "FormParams"
          "BasicAuth" => "BasicAuth"
          "Options" => "Options"
          "Cookies" => "Cookies"
          "Multipart" | "MultipartFormData" => "MultipartFormData"
          _ => raise ParseError::InvalidSection(name=sec_name, span=sec_span)
        }
        if seen_req_sections.contains(canonical) {
          raise ParseError::InvalidSection(
            name="duplicate section [\{sec_name}]",
            span=sec_span,
          )
        }
        seen_req_sections.push(canonical)
        // Consume section header line
        ignore(cur.read_raw_line())
        match canonical {
          "QueryStringParams" =>
            for ;; {
              cur.skip_trivia()
              if cur.is_eof() ||
                cur.peek_section_header() is Some(_) ||
                cur.peek_is_response_line() ||
                cur.peek_is_request_line() ||
                !cur.peek_is_key_value_line() {
                break
              }
              query_params.push(parse_kv_line(cur))
            }
          "FormParams" => {
            has_form = true
            for ;; {
              cur.skip_trivia()
              if cur.is_eof() ||
                cur.peek_section_header() is Some(_) ||
                cur.peek_is_response_line() ||
                cur.peek_is_request_line() ||
                !cur.peek_is_key_value_line() {
                break
              }
              form_params.push(parse_kv_line(cur))
            }
          }
          "BasicAuth" => {
            cur.skip_trivia()
            if !cur.is_eof() && cur.peek_is_key_value_line() {
              let kv = parse_kv_line(cur)
              let combined = "\{kv.key}:\{kv.value}"
              if combined.contains("{{") {
                headers.push({
                  key: "X-Moontide-BasicAuth",
                  value: combined,
                  span: kv.span,
                })
              } else {
                let encoded = @base64.encode(@utf8.encode(combined))
                headers.push({
                  key: "Authorization",
                  value: "Basic \{encoded}",
                  span: kv.span,
                })
              }
            }
          }
          "Cookies" =>
            for ;; {
              cur.skip_trivia()
              if cur.is_eof() ||
                cur.peek_section_header() is Some(_) ||
                cur.peek_is_response_line() ||
                cur.peek_is_request_line() ||
                !cur.peek_is_key_value_line() {
                break
              }
              let kv = parse_kv_line(cur)
              headers.push({
                key: "Cookie",
                value: "\{kv.key}=\{kv.value}",
                span: kv.span,
              })
            }
          "Options" =>
            for ;; {
              cur.skip_trivia()
              if cur.is_eof() ||
                cur.peek_section_header() is Some(_) ||
                cur.peek_is_response_line() ||
                cur.peek_is_request_line() ||
                !cur.peek_is_key_value_line() {
                break
              }
              let kv = parse_kv_line(cur)
              match kv.key {
                "name" => opt_name = Some(kv.value)
                "timeout" =>
                  match parse_duration_ms(kv.value) {
                    Some(ms) => opt_timeout_ms = Some(ms)
                    None =>
                      raise ParseError::UnexpectedToken(
                        message="invalid timeout duration '\{kv.value}'",
                        span=kv.span,
                      )
                  }
                "delay" =>
                  match parse_duration_ms(kv.value) {
                    Some(ms) => opt_delay_ms = Some(ms)
                    None =>
                      raise ParseError::UnexpectedToken(
                        message="invalid delay duration '\{kv.value}'",
                        span=kv.span,
                      )
                  }
                "retry" => {
                  let r : Int32 = @string.parse_int(kv.value) catch {
                    _ =>
                      raise ParseError::UnexpectedToken(
                        message="invalid retry count '\{kv.value}'",
                        span=kv.span,
                      )
                  }
                  opt_retry = Some(r)
                }
                "retry-interval" =>
                  match parse_duration_ms(kv.value) {
                    Some(ms) => opt_retry_interval_ms = Some(ms)
                    None =>
                      raise ParseError::UnexpectedToken(
                        message="invalid retry-interval duration '\{kv.value}'",
                        span=kv.span,
                      )
                  }
                "location" =>
                  match kv.value {
                    "true" => opt_location = Some(true)
                    "false" => opt_location = Some(false)
                    _ =>
                      raise ParseError::UnexpectedToken(
                        message="invalid boolean '\{kv.value}' for location",
                        span=kv.span,
                      )
                  }
                "insecure" =>
                  match kv.value {
                    "true" => opt_insecure = Some(true)
                    "false" => opt_insecure = Some(false)
                    _ =>
                      raise ParseError::UnexpectedToken(
                        message="invalid boolean '\{kv.value}' for insecure",
                        span=kv.span,
                      )
                  }
                "variable" | "http2" | "http3" | "verbose" | "very-verbose" =>
                  ()
                _ =>
                  raise ParseError::UnexpectedToken(
                    message="unknown [Options] key '\{kv.key}'",
                    span=kv.span,
                  )
              }
            }
          _ => {
            // MultipartFormData (`[Multipart]` / `[MultipartFormData]`)
            has_multipart = true
            for ;; {
              cur.skip_trivia()
              if cur.is_eof() ||
                cur.peek_section_header() is Some(_) ||
                cur.peek_is_response_line() ||
                cur.peek_is_request_line() ||
                !cur.peek_is_key_value_line() {
                break
              }
              multipart_params.push(parse_kv_line(cur))
            }
          }
        }
      }
    }
  }
  // Optional request body
  cur.skip_trivia()
  let body : RequestBody = if has_multipart {
    Multipart(multipart_params)
  } else if has_form {
    Form(form_params)
  } else {
    let saved = cur.save()
    ignore(cur.skip_hspaces())
    match cur.peek() {
      Some(123) => Json(parse_json_body(cur))
      Some(91) =>
        if cur.peek_section_header() is Some(_) {
          cur.restore(saved)
          Empty
        } else {
          Json(parse_json_body(cur))
        }
      Some(96) =>
        if cur.starts_with("```") {
          Text(parse_multiline_body(cur))
        } else {
          cur.restore(saved)
          Empty
        }
      _ =>
        if cur.starts_with("file,") {
          FileRef(parse_file_ref_body(cur))
        } else if cur.starts_with("base64,") {
          Base64(parse_prefixed_semicolon_body(cur, "base64,"))
        } else if cur.starts_with("hex,") {
          Hex(parse_prefixed_semicolon_body(cur, "hex,"))
        } else {
          cur.restore(saved)
          Empty
        }
    }
  }
  let options : EntryOptions = {
    name: opt_name,
    timeout_ms: opt_timeout_ms,
    delay_ms: opt_delay_ms,
    retry: opt_retry,
    retry_interval_ms: opt_retry_interval_ms,
    location: opt_location,
    insecure: opt_insecure,
  }
  let request : RequestSpec = {
    http_method,
    url,
    headers,
    query_params,
    body,
    options,
    span: cur.span_from(req_start),
  }
  // Optional ResponseSpec
  cur.skip_trivia()
  let response : ResponseSpec? = if cur.peek_is_response_line() {
    Some(parse_response(cur))
  } else {
    None
  }
  { index, request, response, span: cur.span_from(entry_start), }
}

///|
fn parse_response(cur : Cursor) -> ResponseSpec raise ParseError {
  ignore(cur.skip_hspaces())
  let resp_start = cur.save()
  ignore(cur.consume_str("HTTP"))
  let version : HttpVersionMatcher = if cur.consume_str("/1.0") {
    Http10
  } else if cur.consume_str("/1.1") {
    Http11
  } else if cur.consume_str("/2") {
    Http2
  } else if cur.consume_str("/3") {
    Http3
  } else {
    Any
  }
  if cur.skip_hspaces() == 0 {
    raise ParseError::UnexpectedToken(
      message="expected status matcher after HTTP version",
      span=cur.current_span(),
    )
  }
  let status_start = cur.save()
  let status_tok = cur.read_unquoted_value()
  let status : StatusMatcher = if status_tok == "*" {
    Any
  } else if status_tok.length() == 3 &&
    status_tok[1] == 120 &&
    status_tok[2] == 120 &&
    is_ascii_digit(status_tok[0]) {
    Class(status_tok[0].to_int() - 48)
  } else {
    let code : Int32 = @string.parse_int(status_tok) catch {
      _ =>
        raise ParseError::UnexpectedToken(
          message="invalid HTTP status matcher '\{status_tok}'",
          span=cur.span_from(status_start),
        )
    }
    Exact(code)
  }
  let captures : Array[CaptureSpec] = []
  let asserts : Array[AssertSpec] = []
  // Optional implicit response headers (Hurl compat: converted to Header == asserts)
  for ;; {
    cur.skip_trivia()
    if cur.is_eof() ||
      cur.peek_section_header() is Some(_) ||
      cur.peek_is_request_line() {
      break
    }
    if cur.peek_is_key_value_line() {
      let kv = parse_kv_line(cur)
      asserts.push({
        query: Header(kv.key),
        negated: false,
        predicate: Equal(Str(kv.value)),
        span: kv.span,
      })
    } else {
      break
    }
  }
  let seen_resp_sections : Array[String] = []
  for ;; {
    cur.skip_trivia()
    if cur.is_eof() {
      break
    }
    match cur.peek_section_header() {
      None => break
      Some((sec_name, sec_span)) => {
        if sec_name == "Bench" {
          break
        }
        if sec_name != "Captures" && sec_name != "Asserts" {
          raise ParseError::InvalidSection(name=sec_name, span=sec_span)
        }
        if seen_resp_sections.contains(sec_name) {
          raise ParseError::InvalidSection(
            name="duplicate section [\{sec_name}]",
            span=sec_span,
          )
        }
        seen_resp_sections.push(sec_name)
        ignore(cur.read_raw_line())
        if sec_name == "Captures" {
          for ;; {
            cur.skip_trivia()
            if cur.is_eof() ||
              cur.peek_section_header() is Some(_) ||
              cur.peek_is_request_line() {
              break
            }
            if !cur.peek_is_key_value_line() {
              break
            }
            ignore(cur.skip_hspaces())
            let cap_start = cur.save()
            let k_start = cur.offset
            while cur.peek() is Some(c) && !is_eol_char(c) && c != 58 {
              ignore(cur.advance())
            }
            let cap_name = cur.src[k_start:cur.offset].trim().to_owned()
            ignore(cur.advance()) // ':'
            let query = parse_query_expr(cur)
            cur.skip_line_trivia()
            captures.push({
              name: cap_name,
              query,
              span: cur.span_from(cap_start),
            })
          }
        } else {
          // [Asserts]
          for ;; {
            cur.skip_trivia()
            if cur.is_eof() ||
              cur.peek_section_header() is Some(_) ||
              cur.peek_is_request_line() {
              break
            }
            asserts.push(parse_assert_line(cur))
          }
        }
      }
    }
  }
  { version, status, captures, asserts, span: cur.span_from(resp_start), }
}

///|
/// Parse a `.tide` or `.hurl` source string into a `TideDocument` AST.
pub fn parse_document(
  source : String,
  file~ : String = "<input>",
) -> TideDocument raise ParseError {
  let cur = Cursor::new(source, file)
  let entries : Array[Entry] = []
  let mut bench : BenchConfig? = None
  for ;; {
    cur.skip_trivia()
    if cur.is_eof() {
      break
    }
    match cur.peek_section_header() {
      Some(("Bench", sec_span)) => {
        if bench is Some(_) {
          raise ParseError::InvalidSection(
            name="duplicate section [Bench]",
            span=sec_span,
          )
        }
        ignore(cur.read_raw_line())
        bench = Some(parse_bench_section(cur))
      }
      Some((other, sec_span)) =>
        raise ParseError::InvalidSection(name=other, span=sec_span)
      None => {
        let entry = parse_entry(cur, entries.length())
        entries.push(entry)
      }
    }
  }
  if entries.is_empty() && bench is None {
    raise ParseError::UnexpectedEof(
      expected="at least one HTTP request entry",
      span=cur.current_span(),
    )
  }
  { file, entries, bench, }
}
