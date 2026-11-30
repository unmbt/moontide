///|
/// Pure MoonBit RFC 4180 CSV parser & `{{csv("file.csv", "col")}}` data-driven table evaluator
/// for Milestone 2 (`FR-011`).

///|
priv struct CsvTable {
  headers : Array[String]
  rows : Array[Array[String]]
}

///|
fn parse_csv_table(raw : String) -> CsvTable {
  let all_rows : Array[Array[String]] = []
  let len = raw.length()
  let mut i : Int32 = 0
  // Strip optional UTF-8 BOM
  if len > 0 && raw[0] == 0xFEFF {
    i = 1
  }
  while i < len {
    let row : Array[String] = []
    let mut row_has_content = false
    for ;; {
      let field = StringBuilder()
      if i < len && raw[i] == 34 {
        // Quoted field
        row_has_content = true
        i = i + 1
        while i < len {
          if raw[i] == 34 {
            if i + 1 < len && raw[i + 1] == 34 {
              field.write_char('"')
              i = i + 2
            } else {
              i = i + 1
              break
            }
          } else {
            field.write_char(raw[i].to_int().unsafe_to_char())
            i = i + 1
          }
        }
        // Skip optional trailing spaces before delimiter
        while i < len && (raw[i] == 32 || raw[i] == 9) {
          i = i + 1
        }
      } else {
        while i < len && raw[i] != 44 && raw[i] != 10 && raw[i] != 13 {
          row_has_content = true
          field.write_char(raw[i].to_int().unsafe_to_char())
          i = i + 1
        }
      }
      row.push(field.to_string())
      if i < len && raw[i] == 44 {
        // ','
        i = i + 1
        continue
      }
      if i < len && raw[i] == 13 {
        i = i + 1
      }
      if i < len && raw[i] == 10 {
        i = i + 1
      }
      break
    }
    if row_has_content || row.length() > 1 {
      all_rows.push(row)
    }
  }
  if all_rows.is_empty() {
    { headers: [], rows: [], }
  } else {
    let headers : Array[String] = []
    for h in all_rows[0] {
      headers.push(h.trim().to_owned())
    }
    let data_rows : Array[Array[String]] = []
    for r_idx in 1..<all_rows.length() {
      data_rows.push(all_rows[r_idx])
    }
    // If file only had a single row, treat it as both headers and a single data row
    if data_rows.is_empty() {
      data_rows.push(all_rows[0])
    }
    { headers, rows: data_rows, }
  }
}

///|
/// Set the current 0-based row cursor used by `{{csv(...)}}` template calls in `ctx`.
pub fn set_csv_row(ctx : EvalContext, row : Int64) -> Unit {
  ctx.vars["__csv_row"] = Int(row)
}

///|
/// Preload a CSV dataset string into `ctx.vars` (pure, zero-I/O).
pub fn preload_csv_data(
  ctx : EvalContext,
  path : String,
  csv_text : String,
) -> Unit {
  ctx.vars["__csv:\{path}"] = Str(csv_text)
}

///|
/// Preload a JSON Schema document string into `ctx.vars` (pure, zero-I/O).
pub fn preload_json_schema(
  ctx : EvalContext,
  path : String,
  schema_text : String,
) -> Unit {
  ctx.vars["__schema:\{path}"] = Str(schema_text)
}

///|
fn parse_csv_call_args(args_str : String) -> (String, String?) raise EvalError {
  // Parse 1 or 2 arguments respecting quotes: `"users.csv"` or `"users.csv", "email"`
  let args : Array[String] = []
  let len = args_str.length()
  let mut i : Int32 = 0
  while i < len {
    while i < len && (args_str[i] == 32 || args_str[i] == 9) {
      i = i + 1
    }
    if i >= len {
      break
    }
    if args_str[i] == 34 || args_str[i] == 39 {
      let q = args_str[i]
      i = i + 1
      let start = i
      while i < len && args_str[i] != q {
        i = i + 1
      }
      args.push(args_str[start:i].to_owned())
      if i < len {
        i = i + 1
      }
      while i < len && (args_str[i] == 32 || args_str[i] == 9) {
        i = i + 1
      }
      if i < len && args_str[i] == 44 {
        i = i + 1
      }
    } else {
      let start = i
      while i < len && args_str[i] != 44 {
        i = i + 1
      }
      args.push(args_str[start:i].trim().to_owned())
      if i < len && args_str[i] == 44 {
        i = i + 1
      }
    }
  }
  if args.is_empty() || args[0].is_empty() {
    raise EvalError::InvalidFunctionArgs(
      name="csv",
      detail="expected csv(\"path\") or csv(\"path\", \"column\")",
    )
  }
  if args.length() > 2 {
    raise EvalError::InvalidFunctionArgs(
      name="csv",
      detail="expected at most 2 arguments",
    )
  }
  let col : String? = if args.length() == 2 { Some(args[1]) } else { None }
  (args[0], col)
}

///|
fn eval_csv_function(
  args_str : String,
  ctx : EvalContext,
) -> String raise EvalError {
  let (path, col_opt) = parse_csv_call_args(args_str)
  let raw_csv = match ctx.vars.get("__csv:\{path}") {
    Some(Str(s)) => s
    Some(Bytes(b)) => @utf8.decode_lossy(b)
    _ =>
      raise EvalError::InvalidFunctionArgs(
        name="csv",
        detail="CSV dataset '\{path}' was not preloaded into context",
      )
  }
  let table = parse_csv_table(raw_csv)
  if table.rows.is_empty() {
    raise EvalError::InvalidFunctionArgs(
      name="csv",
      detail="CSV dataset '\{path}' has no data rows",
    )
  }
  let row_num : Int64 = match ctx.vars.get("__csv_row") {
    Some(Int(n)) if n >= 0L => n
    _ => 0L
  }
  let row_idx = (row_num % table.rows.length().to_int64()).to_int()
  let row = table.rows[row_idx]
  match col_opt {
    None => if row.length() == 1 { row[0] } else { row.join(",") }
    Some(col_spec) => {
      // First match header name
      for idx, h in table.headers {
        if h == col_spec {
          return if idx < row.length() { row[idx] } else { "" }
        }
      }
      // Fallback: 0-based numeric column index
      let col_idx : Int32? = Some(@string.parse_int(col_spec)) catch {
        _ => None
      }
      match col_idx {
        Some(ci) if ci >= 0 && ci < row.length() => row[ci]
        _ =>
          raise EvalError::InvalidFunctionArgs(
            name="csv",
            detail="column '\{col_spec}' not found in '\{path}'",
          )
      }
    }
  }
}
