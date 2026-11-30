///|
priv struct Cursor {
  file : String
  src : String
  len : Int32
  mut offset : Int32
  mut line : Int32
  mut col : Int32
}

///|
priv struct SavedPos {
  offset : Int32
  line : Int32
  col : Int32
}

///|
fn Cursor::new(src : String, file : String) -> Cursor {
  { file, src, len: src.length(), offset: 0, line: 1, col: 1, }
}

///|
fn Cursor::save(self : Cursor) -> SavedPos {
  { offset: self.offset, line: self.line, col: self.col, }
}

///|
fn Cursor::restore(self : Cursor, pos : SavedPos) -> Unit {
  self.offset = pos.offset
  self.line = pos.line
  self.col = pos.col
}

///|
fn Cursor::is_eof(self : Cursor) -> Bool {
  self.offset >= self.len
}

///|
fn Cursor::peek(self : Cursor) -> UInt16? {
  if self.offset < self.len {
    Some(self.src[self.offset])
  } else {
    None
  }
}

///|
fn Cursor::peek_at(self : Cursor, delta : Int32) -> UInt16? {
  let idx = self.offset + delta
  if idx >= 0 && idx < self.len {
    Some(self.src[idx])
  } else {
    None
  }
}

///|
fn Cursor::advance(self : Cursor) -> UInt16? {
  if self.offset >= self.len {
    return None
  }
  let c = self.src[self.offset]
  self.offset = self.offset + 1
  if c == 10 {
    // '\n'
    self.line = self.line + 1
    self.col = 1
  } else {
    self.col = self.col + 1
  }
  Some(c)
}

///|
fn Cursor::span_from(self : Cursor, start : SavedPos) -> SourceSpan {
  let length = self.offset - start.offset
  {
    file: self.file,
    line: start.line,
    column: start.col,
    offset: start.offset,
    length: if length > 0 {
      length
    } else {
      1
    },
  }
}

///|
fn Cursor::current_span(self : Cursor) -> SourceSpan {
  {
    file: self.file,
    line: self.line,
    column: self.col,
    offset: self.offset,
    length: 1,
  }
}

///|
fn is_hspace(c : UInt16) -> Bool {
  c == 32 || c == 9 // ' ' or '\t'
}

///|
fn is_eol_char(c : UInt16) -> Bool {
  c == 10 || c == 13 // '\n' or '\r'
}

///|
fn is_ascii_alpha(c : UInt16) -> Bool {
  (c >= 65 && c <= 90) || (c >= 97 && c <= 122)
}

///|
fn is_ascii_upper(c : UInt16) -> Bool {
  c >= 65 && c <= 90
}

///|
fn is_ascii_digit(c : UInt16) -> Bool {
  c >= 48 && c <= 57
}

///|
fn is_ascii_alnum(c : UInt16) -> Bool {
  is_ascii_alpha(c) || is_ascii_digit(c)
}

///|
fn Cursor::skip_hspaces(self : Cursor) -> Int32 {
  let mut n : Int32 = 0
  while self.peek() is Some(c) && is_hspace(c) {
    ignore(self.advance())
    n = n + 1
  }
  n
}

///|
fn Cursor::skip_eol(self : Cursor) -> Bool {
  match self.peek() {
    Some(13) => {
      ignore(self.advance())
      if self.peek() == Some(10) {
        ignore(self.advance())
      }
      true
    }
    Some(10) => {
      ignore(self.advance())
      true
    }
    _ => false
  }
}

///|
fn Cursor::skip_to_eol(self : Cursor) -> Unit {
  while self.peek() is Some(c) && !is_eol_char(c) {
    ignore(self.advance())
  }
}

///|
fn Cursor::skip_line_trivia(self : Cursor) -> Unit {
  ignore(self.skip_hspaces())
  if self.peek() == Some(35) {
    // '#'
    self.skip_to_eol()
  }
  ignore(self.skip_eol())
}

///|
/// Skip blank lines and full-line `#` comments.
fn Cursor::skip_trivia(self : Cursor) -> Unit {
  for ;; {
    let saved = self.save()
    ignore(self.skip_hspaces())
    match self.peek() {
      None => break
      Some(10) | Some(13) => ignore(self.skip_eol())
      Some(35) => {
        self.skip_to_eol()
        ignore(self.skip_eol())
      }
      _ => {
        self.restore(saved)
        break
      }
    }
  }
}

///|
fn Cursor::starts_with(self : Cursor, prefix : String) -> Bool {
  let plen = prefix.length()
  if self.offset + plen > self.len {
    return false
  }
  for i in 0..<plen {
    if self.src[self.offset + i] != prefix[i] {
      return false
    }
  }
  true
}

///|
fn Cursor::consume_str(self : Cursor, prefix : String) -> Bool {
  if !self.starts_with(prefix) {
    return false
  }
  for _ in 0..<prefix.length() {
    ignore(self.advance())
  }
  true
}

///|
fn Cursor::read_raw_line(self : Cursor) -> String {
  let start = self.offset
  while self.peek() is Some(c) && !is_eol_char(c) {
    ignore(self.advance())
  }
  let s = self.src[start:self.offset].to_owned()
  ignore(self.skip_eol())
  s
}

///|
/// Read an unquoted value up to end of line, stripping trailing ` # comment` if preceded by space.
fn Cursor::read_unquoted_value(self : Cursor) -> String {
  let start = self.offset
  let mut end_offset = self.offset
  let mut in_template = false
  while self.peek() is Some(c) && !is_eol_char(c) {
    if !in_template && c == 123 && self.peek_at(1) == Some(123) {
      in_template = true
      ignore(self.advance())
      ignore(self.advance())
      end_offset = self.offset
      continue
    }
    if in_template && c == 125 && self.peek_at(1) == Some(125) {
      in_template = false
      ignore(self.advance())
      ignore(self.advance())
      end_offset = self.offset
      continue
    }
    if !in_template &&
      c == 35 &&
      self.offset > start &&
      is_hspace(self.src[self.offset - 1]) {
      // '#' comment preceded by space
      self.skip_to_eol()
      break
    }
    ignore(self.advance())
    end_offset = self.offset
  }
  ignore(self.skip_eol())
  self.src[start:end_offset].trim().to_owned()
}

///|
/// Read a double-quoted string literal with basic escape sequences.
fn Cursor::read_quoted_string(self : Cursor) -> String raise ParseError {
  let start = self.save()
  if self.peek() != Some(34) {
    raise ParseError::UnexpectedToken(
      message="expected '\"' to start quoted string",
      span=self.current_span(),
    )
  }
  ignore(self.advance())
  let buf = StringBuilder()
  for ;; {
    match self.advance() {
      None =>
        raise ParseError::UnexpectedEof(
          expected="closing '\"'",
          span=self.span_from(start),
        )
      Some(34) => return buf.to_string()
      Some(10) | Some(13) =>
        raise ParseError::UnexpectedToken(
          message="unterminated quoted string",
          span=self.span_from(start),
        )
      Some(92) =>
        // backslash escape
        match self.advance() {
          None =>
            raise ParseError::UnexpectedEof(
              expected="escape character",
              span=self.span_from(start),
            )
          Some(34) => buf.write_char('"')
          Some(92) => buf.write_char('\\')
          Some(110) => buf.write_char('\n')
          Some(114) => buf.write_char('\r')
          Some(116) => buf.write_char('\t')
          Some(other) => {
            buf.write_char('\\')
            buf.write_char(other.to_int().unsafe_to_char())
          }
        }
      Some(c) => buf.write_char(c.to_int().unsafe_to_char())
    }
  }
}

///|
/// Read either a `"..."` quoted string or a `/.../` regex literal (Hurl compatibility).
fn Cursor::read_regex_or_quoted_string(
  self : Cursor,
) -> String raise ParseError {
  if self.peek() == Some(47) {
    // '/' regex literal
    let start = self.save()
    ignore(self.advance())
    let buf = StringBuilder()
    for ;; {
      match self.advance() {
        None =>
          raise ParseError::UnexpectedEof(
            expected="closing '/'",
            span=self.span_from(start),
          )
        Some(47) => return buf.to_string()
        Some(10) | Some(13) =>
          raise ParseError::UnexpectedToken(
            message="unterminated regex literal",
            span=self.span_from(start),
          )
        Some(92) =>
          match self.advance() {
            None =>
              raise ParseError::UnexpectedEof(
                expected="escape character in regex",
                span=self.span_from(start),
              )
            Some(47) => buf.write_char('/')
            Some(other) => {
              buf.write_char('\\')
              buf.write_char(other.to_int().unsafe_to_char())
            }
          }
        Some(c) => buf.write_char(c.to_int().unsafe_to_char())
      }
    }
  }
  self.read_quoted_string()
}

///|
/// Read an identifier matching `[A-Za-z0-9_.-]+`.
fn Cursor::read_word(self : Cursor) -> String {
  let start = self.offset
  while self.peek() is Some(c) &&
        (is_ascii_alnum(c) || c == 95 || c == 45 || c == 46) {
    ignore(self.advance())
  }
  self.src[start:self.offset].to_owned()
}

///|
/// Peek if the current line (after optional leading hspaces) is a `[SectionName]` header.
fn Cursor::peek_section_header(self : Cursor) -> (String, SourceSpan)? {
  let saved = self.save()
  ignore(self.skip_hspaces())
  if self.peek() != Some(91) {
    self.restore(saved)
    return None
  }
  let start = self.save()
  ignore(self.advance()) // '['
  let name_start = self.offset
  while self.peek() is Some(c) && (is_ascii_alnum(c) || c == 95 || c == 45) {
    ignore(self.advance())
  }
  let name_end = self.offset
  if name_end == name_start || self.peek() != Some(93) {
    self.restore(saved)
    return None
  }
  ignore(self.advance()) // ']'
  let span = self.span_from(start)
  ignore(self.skip_hspaces())
  let ok = match self.peek() {
    None | Some(10) | Some(13) | Some(35) => true
    _ => false
  }
  let name = self.src[name_start:name_end].to_owned()
  self.restore(saved)
  if ok {
    Some((name, span))
  } else {
    None
  }
}

///|
/// Peek if the current line starts with `HTTP` response status line.
fn Cursor::peek_is_response_line(self : Cursor) -> Bool {
  let saved = self.save()
  ignore(self.skip_hspaces())
  let ok = if self.consume_str("HTTP") {
    match self.peek() {
      Some(47) => true // HTTP/...
      Some(32) | Some(9) => true // HTTP <status>
      _ => false
    }
  } else {
    false
  }
  self.restore(saved)
  ok
}

///|
/// Peek if the current line starts a new HTTP request line (`UPPER_METHOD <url>`).
fn Cursor::peek_is_request_line(self : Cursor) -> Bool {
  let saved = self.save()
  ignore(self.skip_hspaces())
  let start = self.offset
  while self.peek() is Some(c) && (is_ascii_upper(c) || c == 45 || c == 95) {
    ignore(self.advance())
  }
  let end = self.offset
  if end == start {
    self.restore(saved)
    return false
  }
  let word = self.src[start:end].to_owned()
  if word == "HTTP" {
    self.restore(saved)
    return false
  }
  let has_space = self.skip_hspaces() > 0
  let has_url = match self.peek() {
    None | Some(10) | Some(13) | Some(35) => false
    _ => true
  }
  self.restore(saved)
  has_space && has_url
}

///|
/// Peek if the current line looks like `Header-Name: value` (no spaces before `:`).
fn Cursor::peek_is_key_value_line(self : Cursor) -> Bool {
  let saved = self.save()
  ignore(self.skip_hspaces())
  match self.peek() {
    None | Some(10) | Some(13) | Some(35) | Some(91) | Some(123) | Some(96) => {
      self.restore(saved)
      return false
    }
    _ => ()
  }
  let start = self.offset
  while self.peek() is Some(c) && !is_eol_char(c) && c != 58 {
    // ':'
    if is_hspace(c) {
      self.restore(saved)
      return false
    }
    ignore(self.advance())
  }
  let ok = self.offset > start && self.peek() == Some(58)
  self.restore(saved)
  ok
}
