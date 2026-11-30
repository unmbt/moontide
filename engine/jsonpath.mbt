///|
priv enum JsonPathStep {
  Field(String)
  Index(Int32)
  Wildcard
  RecursiveField(String)
}

///|
fn parse_jsonpath(path : String) -> Array[JsonPathStep] raise EvalError {
  let len = path.length()
  if len == 0 || path[0] != 36 {
    // '$'
    raise EvalError::InvalidJsonPath(
      path~,
      detail="JSONPath must start with '$'",
    )
  }
  let steps : Array[JsonPathStep] = []
  let mut i : Int32 = 1
  while i < len {
    let c = path[i]
    if c == 46 {
      // '.'
      if i + 1 < len && path[i + 1] == 46 {
        // '..' recursive descent
        i = i + 2
        let start = i
        while i < len && path[i] != 46 && path[i] != 91 {
          i = i + 1
        }
        let field = path[start:i].to_owned()
        if field.is_empty() {
          raise EvalError::InvalidJsonPath(
            path~,
            detail="expected field name after '..'",
          )
        }
        steps.push(RecursiveField(field))
      } else {
        i = i + 1
        if i < len && path[i] == 42 {
          // '.*'
          steps.push(Wildcard)
          i = i + 1
        } else {
          let start = i
          while i < len && path[i] != 46 && path[i] != 91 {
            i = i + 1
          }
          let field = path[start:i].to_owned()
          if field.is_empty() {
            raise EvalError::InvalidJsonPath(
              path~,
              detail="expected field name after '.'",
            )
          }
          steps.push(Field(field))
        }
      }
    } else if c == 91 {
      // '['
      i = i + 1
      if i >= len {
        raise EvalError::InvalidJsonPath(path~, detail="unterminated '['")
      }
      if path[i] == 42 {
        // '[*]'
        i = i + 1
        if i >= len || path[i] != 93 {
          raise EvalError::InvalidJsonPath(
            path~,
            detail="expected ']' after '*'",
          )
        }
        i = i + 1
        steps.push(Wildcard)
      } else if path[i] == 34 || path[i] == 39 {
        // '["field"]' or "['field']"
        let quote = path[i]
        i = i + 1
        let start = i
        while i < len && path[i] != quote {
          i = i + 1
        }
        if i >= len {
          raise EvalError::InvalidJsonPath(
            path~,
            detail="unterminated quoted key inside '[...]'",
          )
        }
        let field = path[start:i].to_owned()
        i = i + 1
        if i >= len || path[i] != 93 {
          raise EvalError::InvalidJsonPath(
            path~,
            detail="expected ']' after quoted key",
          )
        }
        i = i + 1
        steps.push(Field(field))
      } else {
        // '[index]'
        let start = i
        while i < len && path[i] != 93 {
          i = i + 1
        }
        if i >= len {
          raise EvalError::InvalidJsonPath(path~, detail="unterminated '['")
        }
        let idx_str = path[start:i].trim().to_owned()
        i = i + 1
        let idx : Int32 = @string.parse_int(idx_str) catch {
          _ =>
            raise EvalError::InvalidJsonPath(
              path~,
              detail="invalid array index '\{idx_str}'",
            )
        }
        steps.push(Index(idx))
      }
    } else {
      raise EvalError::InvalidJsonPath(
        path~,
        detail="unexpected character at offset \{i}",
      )
    }
  }
  steps
}

///|
fn collect_recursive_field(
  node : Json,
  field : String,
  out : Array[Json],
) -> Unit {
  match node {
    Object(map) => {
      match map.get(field) {
        Some(v) => out.push(v)
        None => ()
      }
      map.each((_, v) => collect_recursive_field(v, field, out))
    }
    Array(items) =>
      for item in items {
        collect_recursive_field(item, field, out)
      }
    _ => ()
  }
}

///|
fn json_to_value(j : Json) -> Value {
  match j {
    Null => Null
    True => Bool(true)
    False => Bool(false)
    String(s) => Str(s)
    Number(n, repr~) =>
      match repr {
        Some(r) =>
          if !r.contains(".") && !r.contains("e") && !r.contains("E") {
            let i : Int64? = Some(@string.parse_int64(r)) catch { _ => None }
            match i {
              Some(iv) => Int(iv)
              None => Float(n)
            }
          } else {
            Float(n)
          }
        None => {
          let iv = n.to_int64()
          if iv.to_double() == n {
            Int(iv)
          } else {
            Float(n)
          }
        }
      }
    Array(_) | Object(_) => Json(j)
  }
}

///|
fn eval_jsonpath(root : Json, path : String) -> Value? raise EvalError {
  let steps = parse_jsonpath(path)
  let mut current : Array[Json] = [root]
  let mut multi_mode = false
  for step in steps {
    let next : Array[Json] = []
    match step {
      Field(name) =>
        for node in current {
          match node {
            Object(map) =>
              match map.get(name) {
                Some(v) => next.push(v)
                None => ()
              }
            _ => ()
          }
        }
      Index(raw_idx) =>
        for node in current {
          match node {
            Array(items) => {
              let idx = if raw_idx < 0 {
                items.length() + raw_idx
              } else {
                raw_idx
              }
              if idx >= 0 && idx < items.length() {
                next.push(items[idx])
              }
            }
            _ => ()
          }
        }
      Wildcard => {
        multi_mode = true
        for node in current {
          match node {
            Array(items) =>
              for item in items {
                next.push(item)
              }
            Object(map) => map.each((_, v) => next.push(v))
            _ => ()
          }
        }
      }
      RecursiveField(name) => {
        multi_mode = true
        for node in current {
          collect_recursive_field(node, name, next)
        }
      }
    }
    current = next
    if current.is_empty() {
      return None
    }
  }
  if multi_mode {
    Some(Json(Json::array(current)))
  } else {
    Some(json_to_value(current[0]))
  }
}
