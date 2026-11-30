///|
fn value_to_template_string(v : Value) -> String {
  match v {
    Null => "null"
    Bool(b) => if b { "true" } else { "false" }
    Int(n) => n.to_string()
    Float(f) => f.to_string()
    Str(s) => s
    Bytes(b) => @utf8.decode_lossy(b)
    Json(j) =>
      match j {
        String(s) => s
        _ => j.stringify()
      }
  }
}

///|
let hex_chars : String = "0123456789abcdef"

///|
fn write_hex_byte(buf : StringBuilder, b : Int32) -> Unit {
  let hi = (b >> 4) & 0xF
  let lo = b & 0xF
  buf.write_char(hex_chars[hi].to_int().unsafe_to_char())
  buf.write_char(hex_chars[lo].to_int().unsafe_to_char())
}

///|
fn generate_uuid_v4(hooks : DynamicHooks) -> String {
  let hi = (hooks.next_u64)()
  let lo = (hooks.next_u64)()
  let bytes = FixedArray::make(16, 0)
  for i in 0..<8 {
    let shift = (7 - i) * 8
    bytes[i] = ((hi >> shift) & 0xFFUL).to_int()
    bytes[8 + i] = ((lo >> shift) & 0xFFUL).to_int()
  }
  // Set RFC 4122 version 4 and variant 10xx
  bytes[6] = (bytes[6] & 0x0F) | 0x40
  bytes[8] = (bytes[8] & 0x3F) | 0x80
  let buf = StringBuilder()
  for i in 0..<16 {
    if i == 4 || i == 6 || i == 8 || i == 10 {
      buf.write_char('-')
    }
    write_hex_byte(buf, bytes[i])
  }
  buf.to_string()
}

///|
fn eval_dynamic_function(
  fn_name : String,
  args_str : String,
  ctx : EvalContext,
  hooks : DynamicHooks,
) -> String raise EvalError {
  match fn_name {
    "uuid" => {
      if !args_str.is_empty() {
        raise EvalError::InvalidFunctionArgs(
          name="uuid",
          detail="uuid() takes no arguments",
        )
      }
      generate_uuid_v4(hooks)
    }
    "timestamp" => {
      if !args_str.is_empty() {
        raise EvalError::InvalidFunctionArgs(
          name="timestamp",
          detail="timestamp() takes no arguments",
        )
      }
      (hooks.now_ms)().to_string()
    }
    "timestamp_s" => {
      if !args_str.is_empty() {
        raise EvalError::InvalidFunctionArgs(
          name="timestamp_s",
          detail="timestamp_s() takes no arguments",
        )
      }
      ((hooks.now_ms)() / 1000L).to_string()
    }
    "random_int" => {
      let parts : Array[String] = []
      for p in args_str.split(",") {
        parts.push(p.trim().to_owned())
      }
      if parts.length() != 2 {
        raise EvalError::InvalidFunctionArgs(
          name="random_int",
          detail="expected 2 arguments (min, max)",
        )
      }
      let min_v : Int64 = @string.parse_int64(parts[0]) catch {
        _ =>
          raise EvalError::InvalidFunctionArgs(
            name="random_int",
            detail="invalid min integer '\{parts[0]}'",
          )
      }
      let max_v : Int64 = @string.parse_int64(parts[1]) catch {
        _ =>
          raise EvalError::InvalidFunctionArgs(
            name="random_int",
            detail="invalid max integer '\{parts[1]}'",
          )
      }
      if min_v > max_v {
        raise EvalError::InvalidFunctionArgs(
          name="random_int",
          detail="min (\{min_v}) must be <= max (\{max_v})",
        )
      }
      let span = (max_v - min_v).reinterpret_as_uint64() + 1UL
      let r = (hooks.next_u64)()
      let offset = if span == 0UL { r } else { r % span }
      (min_v + offset.reinterpret_as_int64()).to_string()
    }
    "csv" => eval_csv_function(args_str, ctx)
    _ => raise EvalError::UnknownFunction(name=fn_name)
  }
}

///|
/// Render `{{var}}` and built-in dynamic function expressions in a template string.
pub fn render_template(
  template : String,
  ctx : EvalContext,
  hooks : DynamicHooks,
) -> String raise EvalError {
  let buf = StringBuilder()
  let len = template.length()
  let mut i : Int32 = 0
  while i < len {
    // Escaped \{{ -> literal {{
    if template[i] == 92 &&
      i + 2 < len &&
      template[i + 1] == 123 &&
      template[i + 2] == 123 {
      buf.write_string("{{")
      i = i + 3
      continue
    }
    if i + 1 < len && template[i] == 123 && template[i + 1] == 123 {
      let expr_start = i + 2
      let mut j = expr_start
      let mut closed = false
      while j + 1 < len {
        if template[j] == 125 && template[j + 1] == 125 {
          closed = true
          break
        }
        j = j + 1
      }
      if !closed {
        buf.write_string(template[i:].to_owned())
        break
      }
      let expr = template[expr_start:j].trim().to_owned()
      match expr.find("(") {
        Some(open_idx) if expr.has_suffix(")") => {
          let fn_name = expr[:open_idx].trim().to_owned()
          let args_str = expr[open_idx + 1:expr.length() - 1].trim().to_owned()
          buf.write_string(eval_dynamic_function(fn_name, args_str, ctx, hooks))
        }
        _ =>
          match ctx.vars.get(expr) {
            Some(v) => buf.write_string(value_to_template_string(v))
            None => raise EvalError::UnboundVariable(name=expr)
          }
      }
      i = j + 2
    } else {
      buf.write_char(template[i].to_int().unsafe_to_char())
      i = i + 1
    }
  }
  buf.to_string()
}
