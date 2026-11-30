///|
fn ascii_lower_byte(c : UInt16) -> UInt16 {
  if c >= 65 && c <= 90 {
    c + 32
  } else {
    c
  }
}

///|
fn eq_ignore_ascii_case(a : String, b : String) -> Bool {
  if a.length() != b.length() {
    return false
  }
  for i in 0..<a.length() {
    if ascii_lower_byte(a[i]) != ascii_lower_byte(b[i]) {
      return false
    }
  }
  true
}

///|
/// Look up the first response header matching `name` case-insensitively.
pub fn HttpResponse::header(self : HttpResponse, name : String) -> String? {
  for pair in self.headers {
    if eq_ignore_ascii_case(pair.0, name) {
      return Some(pair.1)
    }
  }
  None
}

///|
/// Decode the response body as UTF-8 text.
pub fn HttpResponse::body_text(
  self : HttpResponse,
) -> String raise TransportError {
  @utf8.decode(self.body) catch {
    _ =>
      raise TransportError::ProtocolError(detail="invalid UTF-8 response body")
  }
}
