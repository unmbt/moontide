///|
/// Pure MoonBit JSON Schema validator (Draft-07 / 2020-12 core subset) for Milestone 2 (`FR-011`).

///|
fn js_resolve_ref(root : Json, ref_str : String) -> Json? {
  if ref_str == "#" {
    return Some(root)
  }
  if !ref_str.has_prefix("#/") {
    return None
  }
  let mut cur = root
  let path = ref_str[2:].to_owned()
  for seg in path.split("/") {
    let unescaped = seg
      .to_owned()
      .replace_all(old="~1", new="/")
      .replace_all(old="~0", new="~")
    match cur {
      Object(m) =>
        match m.get(unescaped) {
          Some(next) => cur = next
          None => return None
        }
      Array(arr) => {
        let idx : Int32 = @string.parse_int(unescaped) catch {
          _ => return None
        }
        if idx >= 0 && idx < arr.length() {
          cur = arr[idx]
        } else {
          return None
        }
      }
      _ => return None
    }
  }
  Some(cur)
}

///|
fn js_matches_single_type(val : Json, expected : String) -> Bool {
  match (val, expected) {
    (Null, "null") => true
    (True, "boolean") | (False, "boolean") => true
    (String(_), "string") => true
    (Array(_), "array") => true
    (Object(_), "object") => true
    (Number(_, ..), "number") => true
    (Number(n, ..), "integer") => n == n.floor()
    _ => false
  }
}

///|
fn js_check_format(fmt : String, s : String) -> Bool {
  match fmt {
    "email" =>
      match s.find("@") {
        Some(at) if at > 0 && at + 1 < s.length() => {
          let domain = s[at + 1:].to_owned()
          domain.contains(".") &&
          !domain.has_prefix(".") &&
          !domain.has_suffix(".")
        }
        _ => false
      }
    "uuid" =>
      regex_matches(
        "^[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12}$",
        s,
      )
    "uri" =>
      s.has_prefix("http://") || s.has_prefix("https://") || s.contains("://")
    "date" => regex_matches("^[0-9]{4}-[0-9]{2}-[0-9]{2}$", s)
    "date-time" =>
      regex_matches(
        "^[0-9]{4}-[0-9]{2}-[0-9]{2}[T ][0-9]{2}:[0-9]{2}:[0-9]{2}", s,
      )
    "ipv4" => regex_matches("^([0-9]{1,3}\\.){3}[0-9]{1,3}$", s)
    _ => true
  }
}

///|
fn js_validate_node(
  root : Json,
  schema : Json,
  value : Json,
  path : String,
  depth : Int32,
) -> Result[Unit, String] {
  if depth > 64 {
    return Err("\{path}: schema recursion depth exceeded")
  }
  match schema {
    True => return Ok(())
    False => return Err("\{path}: value disallowed by false schema")
    Object(s) => {
      // $ref
      match s.get("$ref") {
        Some(String(ref_str)) =>
          match js_resolve_ref(root, ref_str) {
            Some(target) =>
              match js_validate_node(root, target, value, path, depth + 1) {
                Err(e) => return Err(e)
                Ok(_) => ()
              }
            None => return Err("\{path}: unresolved $ref '\{ref_str}'")
          }
        _ => ()
      }
      // type
      match s.get("type") {
        Some(String(t)) =>
          if !js_matches_single_type(value, t) {
            return Err("\{path}: expected type '\{t}'")
          }
        Some(Array(ts)) => {
          let mut ok = false
          for t in ts {
            match t {
              String(tn) =>
                if js_matches_single_type(value, tn) {
                  ok = true
                  break
                }
              _ => ()
            }
          }
          if !ok {
            return Err("\{path}: value does not match any allowed type")
          }
        }
        _ => ()
      }
      // const
      match s.get("const") {
        Some(c) =>
          if value != c {
            return Err("\{path}: expected const \{c.stringify()}")
          }
        None => ()
      }
      // enum
      match s.get("enum") {
        Some(Array(allowed)) => {
          let mut ok = false
          for item in allowed {
            if item == value {
              ok = true
              break
            }
          }
          if !ok {
            return Err("\{path}: value not in enum")
          }
        }
        _ => ()
      }
      // Combinators: allOf, anyOf, oneOf, not
      match s.get("allOf") {
        Some(Array(subs)) =>
          for sub in subs {
            match js_validate_node(root, sub, value, path, depth + 1) {
              Err(e) => return Err(e)
              Ok(_) => ()
            }
          }
        _ => ()
      }
      match s.get("anyOf") {
        Some(Array(subs)) => {
          let mut any_ok = false
          for sub in subs {
            if js_validate_node(root, sub, value, path, depth + 1) is Ok(_) {
              any_ok = true
              break
            }
          }
          if !any_ok {
            return Err("\{path}: failed all branches of anyOf")
          }
        }
        _ => ()
      }
      match s.get("oneOf") {
        Some(Array(subs)) => {
          let mut match_count : Int32 = 0
          for sub in subs {
            if js_validate_node(root, sub, value, path, depth + 1) is Ok(_) {
              match_count = match_count + 1
            }
          }
          if match_count != 1 {
            return Err(
              "\{path}: expected exactly 1 branch of oneOf to match, got \{match_count}",
            )
          }
        }
        _ => ()
      }
      match s.get("not") {
        Some(sub) =>
          if js_validate_node(root, sub, value, path, depth + 1) is Ok(_) {
            return Err("\{path}: value matched forbidden 'not' schema")
          }
        None => ()
      }
      // String constraints
      match value {
        String(str_val) => {
          let char_len = str_val.char_length()
          match s.get("minLength") {
            Some(Number(n, ..)) if char_len < n.to_int() =>
              return Err("\{path}: string length \{char_len} < minLength \{n}")
            _ => ()
          }
          match s.get("maxLength") {
            Some(Number(n, ..)) if char_len > n.to_int() =>
              return Err("\{path}: string length \{char_len} > maxLength \{n}")
            _ => ()
          }
          match s.get("pattern") {
            Some(String(pat)) =>
              if !regex_matches(pat, str_val) {
                return Err("\{path}: string does not match pattern '\{pat}'")
              }
            _ => ()
          }
          match s.get("format") {
            Some(String(fmt)) =>
              if !js_check_format(fmt, str_val) {
                return Err("\{path}: string does not match format '\{fmt}'")
              }
            _ => ()
          }
        }
        Number(num_val, ..) => {
          match s.get("minimum") {
            Some(Number(min_v, ..)) =>
              if s.get("exclusiveMinimum") is Some(True) {
                if num_val <= min_v {
                  return Err("\{path}: \{num_val} <= exclusiveMinimum \{min_v}")
                }
              } else if num_val < min_v {
                return Err("\{path}: \{num_val} < minimum \{min_v}")
              }
            _ => ()
          }
          match s.get("exclusiveMinimum") {
            Some(Number(min_v, ..)) if num_val <= min_v =>
              return Err("\{path}: \{num_val} <= exclusiveMinimum \{min_v}")
            _ => ()
          }
          match s.get("maximum") {
            Some(Number(max_v, ..)) =>
              if s.get("exclusiveMaximum") is Some(True) {
                if num_val >= max_v {
                  return Err("\{path}: \{num_val} >= exclusiveMaximum \{max_v}")
                }
              } else if num_val > max_v {
                return Err("\{path}: \{num_val} > maximum \{max_v}")
              }
            _ => ()
          }
          match s.get("exclusiveMaximum") {
            Some(Number(max_v, ..)) if num_val >= max_v =>
              return Err("\{path}: \{num_val} >= exclusiveMaximum \{max_v}")
            _ => ()
          }
          match s.get("multipleOf") {
            Some(Number(m, ..)) if m > 0.0 => {
              let q = num_val / m
              let diff = (q - q.round()).abs()
              if diff > 1.0e-9 {
                return Err("\{path}: \{num_val} is not a multiple of \{m}")
              }
            }
            _ => ()
          }
        }
        Array(items_arr) => {
          let alen = items_arr.length()
          match s.get("minItems") {
            Some(Number(n, ..)) if alen < n.to_int() =>
              return Err("\{path}: array length \{alen} < minItems \{n}")
            _ => ()
          }
          match s.get("maxItems") {
            Some(Number(n, ..)) if alen > n.to_int() =>
              return Err("\{path}: array length \{alen} > maxItems \{n}")
            _ => ()
          }
          if s.get("uniqueItems") is Some(True) {
            for i in 0..<alen {
              for j in (i + 1)..<alen {
                if items_arr[i] == items_arr[j] {
                  return Err("\{path}: duplicate array items at \{i} and \{j}")
                }
              }
            }
          }
          let mut prefix_len : Int32 = 0
          match s.get("prefixItems") {
            Some(Array(tuple_schemas)) => {
              prefix_len = tuple_schemas.length()
              for idx, sub in tuple_schemas {
                if idx < alen {
                  match
                    js_validate_node(
                      root,
                      sub,
                      items_arr[idx],
                      "\{path}[\{idx}]",
                      depth + 1,
                    ) {
                    Err(e) => return Err(e)
                    Ok(_) => ()
                  }
                }
              }
            }
            _ => ()
          }
          match s.get("items") {
            Some(Array(tuple_schemas)) =>
              for idx, sub in tuple_schemas {
                if idx < alen {
                  match
                    js_validate_node(
                      root,
                      sub,
                      items_arr[idx],
                      "\{path}[\{idx}]",
                      depth + 1,
                    ) {
                    Err(e) => return Err(e)
                    Ok(_) => ()
                  }
                }
              }
            Some(item_schema) =>
              for idx in prefix_len..<alen {
                match
                  js_validate_node(
                    root,
                    item_schema,
                    items_arr[idx],
                    "\{path}[\{idx}]",
                    depth + 1,
                  ) {
                  Err(e) => return Err(e)
                  Ok(_) => ()
                }
              }
            None => ()
          }
        }
        Object(obj) => {
          let olen = obj.length()
          match s.get("minProperties") {
            Some(Number(n, ..)) if olen < n.to_int() =>
              return Err(
                "\{path}: object has \{olen} properties < minProperties \{n}",
              )
            _ => ()
          }
          match s.get("maxProperties") {
            Some(Number(n, ..)) if olen > n.to_int() =>
              return Err(
                "\{path}: object has \{olen} properties > maxProperties \{n}",
              )
            _ => ()
          }
          match s.get("required") {
            Some(Array(req_keys)) =>
              for rk in req_keys {
                match rk {
                  String(k) =>
                    if !obj.contains(k) {
                      return Err("\{path}: missing required property '\{k}'")
                    }
                  _ => ()
                }
              }
            _ => ()
          }
          let props_map : Map[String, Json]? = match s.get("properties") {
            Some(Object(pm)) => Some(pm)
            _ => None
          }
          let pattern_props : Map[String, Json]? = match
            s.get("patternProperties") {
            Some(Object(pp)) => Some(pp)
            _ => None
          }
          let addl = s.get("additionalProperties")
          let mut first_err : String? = None
          obj.each((k, v) => {
            if first_err is Some(_) {
              return
            }
            let mut matched_schema = false
            match props_map {
              Some(pm) =>
                match pm.get(k) {
                  Some(ps) => {
                    matched_schema = true
                    match
                      js_validate_node(root, ps, v, "\{path}.\{k}", depth + 1) {
                      Err(e) => {
                        first_err = Some(e)
                        return
                      }
                      Ok(_) => ()
                    }
                  }
                  None => ()
                }
              None => ()
            }
            match pattern_props {
              Some(pp) =>
                pp.each((pat, ps) => {
                  if first_err is Some(_) {
                    return
                  }
                  if regex_matches(pat, k) {
                    matched_schema = true
                    match
                      js_validate_node(root, ps, v, "\{path}.\{k}", depth + 1) {
                      Err(e) => first_err = Some(e)
                      Ok(_) => ()
                    }
                  }
                })
              None => ()
            }
            if first_err is Some(_) {
              return
            }
            if !matched_schema {
              match addl {
                Some(False) =>
                  first_err = Some(
                    "\{path}.\{k}: additional property not allowed",
                  )
                Some(addl_schema) =>
                  match
                    js_validate_node(
                      root,
                      addl_schema,
                      v,
                      "\{path}.\{k}",
                      depth + 1,
                    ) {
                    Err(e) => first_err = Some(e)
                    Ok(_) => ()
                  }
                None => ()
              }
            }
          })
          match first_err {
            Some(e) => return Err(e)
            None => ()
          }
        }
        _ => ()
      }
      Ok(())
    }
    _ => Err("\{path}: invalid JSON schema node")
  }
}

///|
/// Validate a JSON instance against a JSON Schema document.
pub fn validate_json_schema(
  schema : Json,
  value : Json,
) -> Result[Unit, String] {
  js_validate_node(schema, schema, value, "$", 0)
}
