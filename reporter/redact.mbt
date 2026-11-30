///|
fn is_sensitive_header(name : String) -> Bool {
  match name.to_lower() {
    "authorization"
    | "proxy-authorization"
    | "cookie"
    | "set-cookie"
    | "x-api-key"
    | "x-auth-token" => true
    _ => false
  }
}

///|
/// Redact sensitive HTTP header values (`Authorization`, `Cookie`, `Set-Cookie`, etc.).
pub fn redact_headers(
  headers : Array[(String, String)],
) -> Array[(String, String)] {
  let out : Array[(String, String)] = []
  for pair in headers {
    if is_sensitive_header(pair.0) {
      out.push((pair.0, "[REDACTED]"))
    } else {
      out.push(pair)
    }
  }
  out
}
