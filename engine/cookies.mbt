///|
/// Full Cookie Jar attribute parsing, storage, matching, and Hurl `cookie "name[Attr]"` query support.

///|
priv struct CookieRecord {
  name : String
  value : String
  path : String?
  domain : String?
  max_age : Int64?
  expires : String?
  secure : Bool
  http_only : Bool
  same_site : String?
}

///|
fn parse_set_cookie_header(header_val : String) -> CookieRecord? {
  let parts : Array[String] = []
  for seg in header_val.split(";") {
    parts.push(seg.trim().to_owned())
  }
  if parts.is_empty() {
    return None
  }
  let (name, value) = match parts[0].find("=") {
    Some(eq) => {
      let k = parts[0][:eq].trim().to_owned()
      let v = parts[0][eq + 1:].trim().to_owned()
      if k.is_empty() {
        return None
      }
      (k, v)
    }
    None => return None
  }
  let mut path : String? = None
  let mut domain : String? = None
  let mut max_age : Int64? = None
  let mut expires : String? = None
  let mut secure = false
  let mut http_only = false
  let mut same_site : String? = None
  for idx in 1..<parts.length() {
    let attr = parts[idx]
    if attr.is_empty() {
      continue
    }
    match attr.find("=") {
      Some(eq) => {
        let ak = attr[:eq].trim().to_owned().to_lower()
        let av = attr[eq + 1:].trim().to_owned()
        match ak {
          "path" => path = Some(av)
          "domain" =>
            domain = Some(av.trim_start(chars=".").to_owned().to_lower())
          "max-age" => {
            let ma : Int64? = Some(@string.parse_int64(av)) catch { _ => None }
            max_age = ma
          }
          "expires" => expires = Some(av)
          "samesite" => same_site = Some(av)
          _ => ()
        }
      }
      None =>
        match attr.to_lower() {
          "secure" => secure = true
          "httponly" => http_only = true
          _ => ()
        }
    }
  }
  Some({
    name,
    value,
    path,
    domain,
    max_age,
    expires,
    secure,
    http_only,
    same_site,
  })
}

///|
fn cookie_record_to_json(c : CookieRecord) -> Json {
  let m : Map[String, Json] = Map([])
  m["name"] = Json::string(c.name)
  m["value"] = Json::string(c.value)
  match c.path {
    Some(p) => m["path"] = Json::string(p)
    None => ()
  }
  match c.domain {
    Some(d) => m["domain"] = Json::string(d)
    None => ()
  }
  match c.max_age {
    Some(ma) => m["maxAge"] = Json::number(ma.to_double())
    None => ()
  }
  match c.expires {
    Some(ex) => m["expires"] = Json::string(ex)
    None => ()
  }
  m["secure"] = Json::boolean(c.secure)
  m["httpOnly"] = Json::boolean(c.http_only)
  match c.same_site {
    Some(ss) => m["sameSite"] = Json::string(ss)
    None => ()
  }
  Json::object(m)
}

///|
fn cookie_record_from_json(j : Json) -> CookieRecord? {
  match j {
    Object(m) => {
      let name = match m.get("name") {
        Some(String(s)) => s
        _ => return None
      }
      let value = match m.get("value") {
        Some(String(s)) => s
        _ => return None
      }
      let path = match m.get("path") {
        Some(String(s)) => Some(s)
        _ => None
      }
      let domain = match m.get("domain") {
        Some(String(s)) => Some(s)
        _ => None
      }
      let max_age = match m.get("maxAge") {
        Some(Number(n, ..)) => Some(n.to_int64())
        _ => None
      }
      let expires = match m.get("expires") {
        Some(String(s)) => Some(s)
        _ => None
      }
      let secure = m.get("secure") is Some(True)
      let http_only = m.get("httpOnly") is Some(True)
      let same_site = match m.get("sameSite") {
        Some(String(s)) => Some(s)
        _ => None
      }
      Some({
        name,
        value,
        path,
        domain,
        max_age,
        expires,
        secure,
        http_only,
        same_site,
      })
    }
    _ => None
  }
}

///|
fn is_expired_cookie(c : CookieRecord) -> Bool {
  match c.max_age {
    Some(ma) if ma <= 0L => return true
    _ => ()
  }
  match c.expires {
    Some(ex) =>
      // Classic cookie deletion sentinel: Thu, 01 Jan 1970 00:00:00 GMT
      ex.contains("1970")
    None => false
  }
}

///|
fn apply_response_cookies(
  headers : Array[(String, String)],
  ctx : EvalContext,
) -> Map[String, CookieRecord] {
  let resp_records : Map[String, CookieRecord] = Map([])
  for h in headers {
    if h.0.to_lower() == "set-cookie" {
      match parse_set_cookie_header(h.1) {
        Some(rec) => {
          resp_records[rec.name] = rec
          if is_expired_cookie(rec) {
            ctx.cookies.remove(rec.name)
            ctx.vars.remove("__cookie_meta:\{rec.name}")
          } else {
            ctx.cookies[rec.name] = rec.value
            ctx.vars["__cookie_meta:\{rec.name}"] = Json(
              cookie_record_to_json(rec),
            )
          }
        }
        None => ()
      }
    }
  }
  resp_records
}

///|
fn parse_url_host_path(url : String) -> (Bool, String, String) {
  let (is_https, rest) = if url.has_prefix("https://") {
    (true, url[8:].to_owned())
  } else if url.has_prefix("http://") {
    (false, url[7:].to_owned())
  } else {
    (false, url)
  }
  let (host_port, path) = match rest.find("/") {
    Some(idx) => {
      let hp = rest[:idx].to_owned()
      let raw_p = rest[idx:].to_owned()
      let p = match raw_p.find("?") {
        Some(q) => raw_p[:q].to_owned()
        None => raw_p
      }
      (hp, p)
    }
    None => (rest, "/")
  }
  let host = match host_port.find(":") {
    Some(colon) => host_port[:colon].to_owned().to_lower()
    None => host_port.to_lower()
  }
  (is_https, host, path)
}

///|
fn cookie_matches_url(rec : CookieRecord, url : String) -> Bool {
  let (is_https, host, req_path) = parse_url_host_path(url)
  if rec.secure && !is_https {
    return false
  }
  match rec.domain {
    Some(dom) if !dom.is_empty() =>
      if host != dom && !host.has_suffix(".\{dom}") {
        return false
      }
    _ => ()
  }
  match rec.path {
    Some(cp) if !cp.is_empty() && cp != "/" =>
      if !req_path.has_prefix(cp) {
        return false
      }
    _ => ()
  }
  true
}

///|
/// Evaluate Hurl `cookie "name"` or `cookie "name[Attr]"` query.
fn eval_cookie_query(
  spec : String,
  resp_cookies : Map[String, CookieRecord],
  ctx : EvalContext,
) -> Value? {
  let (cookie_name, attr_opt) : (String, String?) = match spec.find("[") {
    Some(br) if spec.has_suffix("]") =>
      (
        spec[:br].to_owned(),
        Some(spec[br + 1:spec.length() - 1].to_owned().to_lower()),
      )
    _ => (spec, None)
  }
  let rec_opt : CookieRecord? = match resp_cookies.get(cookie_name) {
    Some(r) => Some(r)
    None =>
      match ctx.vars.get("__cookie_meta:\{cookie_name}") {
        Some(Json(j)) => cookie_record_from_json(j)
        _ =>
          match ctx.cookies.get(cookie_name) {
            Some(v) =>
              Some({
                name: cookie_name,
                value: v,
                path: None,
                domain: None,
                max_age: None,
                expires: None,
                secure: false,
                http_only: false,
                same_site: None,
              })
            None => None
          }
      }
  }
  match rec_opt {
    None => None
    Some(rec) =>
      match attr_opt {
        None | Some("value") => Some(Str(rec.value))
        Some("path") =>
          match rec.path {
            Some(p) => Some(Str(p))
            None => None
          }
        Some("domain") =>
          match rec.domain {
            Some(d) => Some(Str(d))
            None => None
          }
        Some("max-age") =>
          match rec.max_age {
            Some(ma) => Some(Int(ma))
            None => None
          }
        Some("expires") =>
          match rec.expires {
            Some(e) => Some(Str(e))
            None => None
          }
        Some("secure") => if rec.secure { Some(Bool(true)) } else { None }
        Some("httponly") => if rec.http_only { Some(Bool(true)) } else { None }
        Some("samesite") =>
          match rec.same_site {
            Some(ss) => Some(Str(ss))
            None => None
          }
        _ => None
      }
  }
}
