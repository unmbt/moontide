///|
fn extract_template_expressions(template : String) -> Array[String] {
  let out : Array[String] = []
  let len = template.length()
  let mut i : Int32 = 0
  while i + 1 < len {
    // Check escaped \{{
    if template[i] == 92 &&
      i + 2 < len &&
      template[i + 1] == 123 &&
      template[i + 2] == 123 {
      i = i + 3
      continue
    }
    if template[i] == 123 && template[i + 1] == 123 {
      let expr_start = i + 2
      let mut j = expr_start
      let mut found = false
      while j + 1 < len {
        if template[j] == 125 && template[j + 1] == 125 {
          let expr = template[expr_start:j].trim().to_owned()
          out.push(expr)
          i = j + 2
          found = true
          break
        }
        j = j + 1
      }
      if !found {
        break
      }
    } else {
      i = i + 1
    }
  }
  out
}

///|
fn is_builtin_fn_expr(expr : String) -> (Bool, String?) {
  match expr.find("(") {
    None => (false, None)
    Some(open_idx) => {
      if !expr.has_suffix(")") {
        return (true, Some("malformed function call '\{expr}'"))
      }
      let fn_name = expr[:open_idx].trim().to_owned()
      let args_str = expr[open_idx + 1:expr.length() - 1].trim().to_owned()
      match fn_name {
        "uuid" | "timestamp" | "timestamp_s" =>
          if args_str.is_empty() {
            (true, None)
          } else {
            (true, Some("'\{fn_name}()' takes no arguments"))
          }
        "random_int" =>
          if args_str.contains(",") {
            (true, None)
          } else {
            (true, Some("'random_int(min, max)' requires two arguments"))
          }
        "csv" =>
          if args_str.is_empty() {
            (true, Some("'csv(...)' requires at least a file path"))
          } else {
            (true, None)
          }
        _ => (true, Some("unknown built-in function '\{fn_name}'"))
      }
    }
  }
}

///|
fn extract_csv_arg_path(expr : String) -> String? {
  match expr.find("(") {
    None => None
    Some(open_idx) => {
      if !expr.has_suffix(")") {
        return None
      }
      let fn_name = expr[:open_idx].trim().to_owned()
      if fn_name != "csv" {
        return None
      }
      let args_str = expr[open_idx + 1:expr.length() - 1].trim().to_owned()
      let first_arg = match args_str.find(",") {
        Some(comma) => args_str[:comma].trim().to_owned()
        None => args_str
      }
      if first_arg.length() >= 2 &&
        (
          (first_arg.has_prefix("\"") && first_arg.has_suffix("\"")) ||
          (first_arg.has_prefix("'") && first_arg.has_suffix("'"))
        ) {
        Some(first_arg[1:first_arg.length() - 1].to_owned())
      } else if !first_arg.is_empty() {
        Some(first_arg)
      } else {
        None
      }
    }
  }
}

///|
/// Parse a multipart file value like `file,path/to/a.txt;` or `file,path/to/a.txt; text/plain`.
pub fn parse_multipart_file_ref(val : String) -> (String, String?)? {
  let trimmed = val.trim().to_owned()
  if !trimmed.has_prefix("file,") {
    return None
  }
  let rest = trimmed[5:].to_owned()
  match rest.find(";") {
    Some(semi) => {
      let path = rest[:semi].trim().to_owned()
      if path.is_empty() {
        return None
      }
      let ct = rest[semi + 1:].trim().to_owned()
      Some((path, if ct.is_empty() { None } else { Some(ct) }))
    }
    None => None
  }
}

///|
fn check_template_vars(
  template : String,
  bound : Map[String, Bool],
  span : SourceSpan,
  diags : Array[Diagnostic],
) -> Unit {
  for expr in extract_template_expressions(template) {
    if expr.is_empty() {
      diags.push({
        severity: Error,
        code: "E002",
        message: "empty template expression '{{}}'",
        span,
      })
      continue
    }
    let (is_fn, fn_err) = is_builtin_fn_expr(expr)
    if is_fn {
      match fn_err {
        Some(msg) =>
          diags.push({ severity: Error, code: "E003", message: msg, span, })
        None =>
          match extract_csv_arg_path(expr) {
            Some(csv_path) =>
              if has_path_traversal(csv_path) {
                diags.push({
                  severity: Error,
                  code: "SEC002",
                  message: "csv path '\{csv_path}' escapes file-root sandbox",
                  span,
                })
              }
            None => ()
          }
      }
    } else if !bound.contains(expr) {
      diags.push({
        severity: Error,
        code: "E001",
        message: "unbound variable '\{expr}'",
        span,
      })
    }
  }
}

///|
fn is_valid_threshold_metric(metric : String) -> Bool {
  match metric {
    "min"
    | "mean"
    | "p50"
    | "p75"
    | "p90"
    | "p95"
    | "p99"
    | "p99.9"
    | "p999"
    | "max"
    | "error_rate"
    | "rps" => true
    _ =>
      if metric.has_prefix("step.") {
        let rest = metric[5:].to_owned()
        match rest.find(".") {
          Some(dot) => {
            let field = rest[dot + 1:].to_owned()
            match field {
              "min"
              | "mean"
              | "p50"
              | "p75"
              | "p90"
              | "p95"
              | "p99"
              | "p99.9"
              | "p999"
              | "max"
              | "error_rate"
              | "rps" => true
              _ => false
            }
          }
          None => false
        }
      } else {
        false
      }
  }
}

///|
fn has_path_traversal(path : String) -> Bool {
  if path.has_prefix("/") || path.has_prefix("\\") {
    return true
  }
  if path.length() >= 2 && path[1] == 58 {
    // Windows drive letter e.g. C:...
    return true
  }
  for part in path.split("/") {
    let p = part.to_owned()
    if p == ".." {
      return true
    }
    for sub in p.split("\\") {
      if sub.to_owned() == ".." {
        return true
      }
    }
  }
  false
}

///|
/// Run static syntax, duplicate-section, and variable-binding checks without I/O.
pub fn check_document(
  doc : TideDocument,
  provided_vars~ : Array[String],
) -> Array[Diagnostic] {
  let diags : Array[Diagnostic] = []
  let bound : Map[String, Bool] = Map([])
  for v in provided_vars {
    bound[v] = true
  }
  for entry in doc.entries {
    let req = entry.request
    check_template_vars(req.url, bound, req.span, diags)
    for h in req.headers {
      check_template_vars(h.value, bound, h.span, diags)
    }
    for q in req.query_params {
      check_template_vars(q.key, bound, q.span, diags)
      check_template_vars(q.value, bound, q.span, diags)
    }
    match req.body {
      Empty => ()
      Text(t) => check_template_vars(t, bound, req.span, diags)
      Json(j) => check_template_vars(j, bound, req.span, diags)
      Form(kvs) =>
        for kv in kvs {
          check_template_vars(kv.key, bound, kv.span, diags)
          check_template_vars(kv.value, bound, kv.span, diags)
        }
      FileRef(path) =>
        if has_path_traversal(path) {
          diags.push({
            severity: Error,
            code: "SEC002",
            message: "file reference '\{path}' escapes file-root sandbox",
            span: req.span,
          })
        }
      Multipart(kvs) =>
        for kv in kvs {
          check_template_vars(kv.key, bound, kv.span, diags)
          match parse_multipart_file_ref(kv.value) {
            Some((path, _)) =>
              if has_path_traversal(path) {
                diags.push({
                  severity: Error,
                  code: "SEC002",
                  message: "multipart file reference '\{path}' escapes file-root sandbox",
                  span: kv.span,
                })
              }
            None => check_template_vars(kv.value, bound, kv.span, diags)
          }
        }
      Base64(_) | Hex(_) => ()
    }
    match entry.response {
      None => ()
      Some(resp) => {
        for cap in resp.captures {
          match cap.query {
            Header(s)
            | Cookie(s)
            | JsonPath(s)
            | XPath(s)
            | Css(s)
            | Regex(s) => check_template_vars(s, bound, cap.span, diags)
            _ => ()
          }
          bound[cap.name] = true
        }
        for a in resp.asserts {
          match a.query {
            Header(s)
            | Cookie(s)
            | JsonPath(s)
            | XPath(s)
            | Css(s)
            | Regex(s) => check_template_vars(s, bound, a.span, diags)
            _ => ()
          }
          match a.predicate {
            JsonSchema(path) =>
              if has_path_traversal(path) {
                diags.push({
                  severity: Error,
                  code: "SEC002",
                  message: "jsonschema path '\{path}' escapes file-root sandbox",
                  span: a.span,
                })
              }
            _ => ()
          }
        }
      }
    }
  }
  match doc.bench {
    None => ()
    Some(b) => {
      let default_span : SourceSpan = {
        file: doc.file,
        line: 1,
        column: 1,
        offset: 0,
        length: 1,
      }
      match b.concurrency {
        Some(c) if c <= 0 =>
          diags.push({
            severity: Error,
            code: "E010",
            message: "[Bench] concurrency must be > 0, got \{c}",
            span: default_span,
          })
        _ => ()
      }
      match b.workers {
        Some(w) if w <= 0 =>
          diags.push({
            severity: Error,
            code: "E011",
            message: "[Bench] workers must be > 0, got \{w}",
            span: default_span,
          })
        _ => ()
      }
      match b.rate_per_sec {
        Some(r) if r <= 0.0 =>
          diags.push({
            severity: Error,
            code: "E013",
            message: "[Bench] rate must be > 0, got \{r}",
            span: default_span,
          })
        _ => ()
      }
      match b.warmup_ms {
        Some(w) if w < 0L =>
          diags.push({
            severity: Error,
            code: "E014",
            message: "[Bench] warmup must be >= 0, got \{w}",
            span: default_span,
          })
        _ => ()
      }
      for rule in b.thresholds {
        if !is_valid_threshold_metric(rule.metric) {
          diags.push({
            severity: Error,
            code: "E012",
            message: "unknown threshold metric '\{rule.metric}'",
            span: rule.span,
          })
        }
      }
    }
  }
  diags
}

///|
fn push_unique_str(arr : Array[String], s : String) -> Unit {
  if !arr.contains(s) {
    arr.push(s)
  }
}

///|
fn collect_csv_from_template(template : String, out : Array[String]) -> Unit {
  for expr in extract_template_expressions(template) {
    match extract_csv_arg_path(expr) {
      Some(p) => push_unique_str(out, p)
      None => ()
    }
  }
}

///|
/// Collect all `{{csv("path"...)}}` file paths referenced anywhere in a `TideDocument`.
pub fn extract_csv_paths(doc : TideDocument) -> Array[String] {
  let out : Array[String] = []
  for entry in doc.entries {
    let req = entry.request
    collect_csv_from_template(req.url, out)
    for h in req.headers {
      collect_csv_from_template(h.value, out)
    }
    for q in req.query_params {
      collect_csv_from_template(q.key, out)
      collect_csv_from_template(q.value, out)
    }
    match req.body {
      Text(t) => collect_csv_from_template(t, out)
      Json(j) => collect_csv_from_template(j, out)
      Form(kvs) | Multipart(kvs) =>
        for kv in kvs {
          collect_csv_from_template(kv.key, out)
          collect_csv_from_template(kv.value, out)
        }
      Empty | FileRef(_) | Base64(_) | Hex(_) => ()
    }
  }
  out
}

///|
/// Collect all `jsonschema "<path>"` paths referenced in a `TideDocument`.
pub fn extract_schema_paths(doc : TideDocument) -> Array[String] {
  let out : Array[String] = []
  for entry in doc.entries {
    match entry.response {
      Some(resp) =>
        for a in resp.asserts {
          match a.predicate {
            JsonSchema(p) =>
              if !p.trim().has_prefix("{") {
                push_unique_str(out, p)
              }
            _ => ()
          }
        }
      None => ()
    }
  }
  out
}

///|
/// Collect all `file,<path>;` references from both direct FileRef bodies and `[MultipartFormData]` fields.
pub fn extract_file_ref_paths(doc : TideDocument) -> Array[String] {
  let out : Array[String] = []
  for entry in doc.entries {
    match entry.request.body {
      FileRef(p) => push_unique_str(out, p)
      Multipart(kvs) =>
        for kv in kvs {
          match parse_multipart_file_ref(kv.value) {
            Some((p, _)) => push_unique_str(out, p)
            None => ()
          }
        }
      _ => ()
    }
  }
  out
}
