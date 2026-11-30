///|
/// Pure MoonBit regex compiler & backtracking matcher with capture groups,
/// alternation (`|`), quantifiers (`*`, `+`, `?`, `{m,n}`, lazy `*?`/`+?`/`??`),
/// character classes (`[...]`, `[^...]`), word boundaries (`\b`, `\B`), and anchors (`^`, `$`).

///|
priv enum ReCharClass {
  AnyChar
  Literal(UInt16)
  Digit(Bool) // true = \d, false = \D
  Word(Bool) // true = \w, false = \W
  Space(Bool) // true = \s, false = \S
  Set(Array[(UInt16, UInt16)], Bool) // ranges, negated
}

///|
priv enum ReNode {
  Empty
  Class(ReCharClass)
  AnchorStart
  AnchorEnd
  WordBoundary(Bool) // true = \b, false = \B
  Seq(Array[ReNode])
  Alt(Array[ReNode])
  Group(Int32, ReNode) // group_idx: 0 = non-capturing, >=1 = capture group
  Repeat(ReNode, Int32, Int32?, Bool) // child, min, max (None = inf), lazy
}

///|
priv struct ReParser {
  pat : String
  len : Int32
  mut pos : Int32
  mut group_count : Int32
}

///|
fn ReParser::new(pat : String) -> ReParser {
  { pat, len: pat.length(), pos: 0, group_count: 0, }
}

///|
fn ReParser::peek(self : ReParser) -> UInt16? {
  if self.pos < self.len {
    Some(self.pat[self.pos])
  } else {
    None
  }
}

///|
fn ReParser::advance(self : ReParser) -> UInt16? {
  if self.pos < self.len {
    let c = self.pat[self.pos]
    self.pos = self.pos + 1
    Some(c)
  } else {
    None
  }
}

///|
fn re_is_word_char(c : UInt16) -> Bool {
  (c >= 48 && c <= 57) ||
  (c >= 65 && c <= 90) ||
  (c >= 97 && c <= 122) ||
  c == 95
}

///|
fn re_is_digit_char(c : UInt16) -> Bool {
  c >= 48 && c <= 57
}

///|
fn re_is_space_char(c : UInt16) -> Bool {
  c == 32 || c == 9 || c == 10 || c == 13 || c == 11 || c == 12
}

///|
fn re_match_class(cls : ReCharClass, ch : UInt16) -> Bool {
  match cls {
    AnyChar => ch != 10
    Literal(c) => ch == c
    Digit(pos) => re_is_digit_char(ch) == pos
    Word(pos) => re_is_word_char(ch) == pos
    Space(pos) => re_is_space_char(ch) == pos
    Set(ranges, negated) => {
      let mut hit = false
      for r in ranges {
        if ch >= r.0 && ch <= r.1 {
          hit = true
          break
        }
      }
      if negated {
        !hit
      } else {
        hit
      }
    }
  }
}

///|
fn re_parse_escape_char(esc : UInt16) -> UInt16 {
  match esc {
    110 => 10 // \n
    114 => 13 // \r
    116 => 9 // \t
    _ => esc
  }
}

///|
fn ReParser::parse_char_set(self : ReParser) -> ReNode {
  // '[' already consumed
  let negated = if self.peek() == Some(94) {
    ignore(self.advance())
    true
  } else {
    false
  }
  let ranges : Array[(UInt16, UInt16)] = []
  let mut first = true
  while self.pos < self.len {
    let c = match self.peek() {
      Some(93) if !first => {
        ignore(self.advance())
        break
      }
      Some(ch) => {
        ignore(self.advance())
        ch
      }
      None => break
    }
    first = false
    if c == 92 {
      // backslash escape inside [...]
      match self.advance() {
        None => ranges.push((92, 92))
        Some(100) => ranges.push((48, 57)) // \d
        Some(119) => {
          ranges.push((48, 57))
          ranges.push((65, 90))
          ranges.push((97, 122))
          ranges.push((95, 95))
        }
        Some(115) => {
          ranges.push((32, 32))
          ranges.push((9, 13))
        }
        Some(esc) => {
          let ec = re_parse_escape_char(esc)
          ranges.push((ec, ec))
        }
      }
    } else if self.peek() == Some(45) &&
      self.pos + 1 < self.len &&
      self.pat[self.pos + 1] != 93 {
      // range a-z
      ignore(self.advance()) // '-'
      let hi_raw = match self.advance() {
        Some(92) =>
          match self.advance() {
            Some(esc) => re_parse_escape_char(esc)
            None => 92
          }
        Some(h) => h
        None => c
      }
      ranges.push((c, hi_raw))
    } else {
      ranges.push((c, c))
    }
  }
  Class(Set(ranges, negated))
}

///|
fn ReParser::parse_quantifier_brace(self : ReParser) -> (Int32, Int32?)? {
  let saved = self.pos
  if self.peek() != Some(123) {
    return None
  }
  ignore(self.advance()) // '{'
  let start_min = self.pos
  while self.peek() is Some(c) && re_is_digit_char(c) {
    ignore(self.advance())
  }
  if self.pos == start_min {
    self.pos = saved
    return None
  }
  let min_s = self.pat[start_min:self.pos].to_owned()
  let min_n : Int32 = @string.parse_int(min_s) catch {
    _ => {
      self.pos = saved
      return None
    }
  }
  match self.peek() {
    Some(125) => {
      // {n}
      ignore(self.advance())
      Some((min_n, Some(min_n)))
    }
    Some(44) => {
      // {n,} or {n,m}
      ignore(self.advance())
      if self.peek() == Some(125) {
        ignore(self.advance())
        Some((min_n, None))
      } else {
        let start_max = self.pos
        while self.peek() is Some(c) && re_is_digit_char(c) {
          ignore(self.advance())
        }
        if self.peek() != Some(125) || self.pos == start_max {
          self.pos = saved
          return None
        }
        let max_s = self.pat[start_max:self.pos].to_owned()
        let max_n : Int32 = @string.parse_int(max_s) catch {
          _ => {
            self.pos = saved
            return None
          }
        }
        ignore(self.advance()) // '}'
        Some((min_n, Some(max_n)))
      }
    }
    _ => {
      self.pos = saved
      None
    }
  }
}

///|
fn ReParser::parse_atom(self : ReParser) -> ReNode? {
  match self.peek() {
    None | Some(124) | Some(41) => None // EOF, '|', ')'
    Some(94) => {
      ignore(self.advance())
      Some(AnchorStart)
    }
    Some(36) => {
      ignore(self.advance())
      Some(AnchorEnd)
    }
    Some(46) => {
      ignore(self.advance())
      Some(Class(AnyChar))
    }
    Some(91) => {
      ignore(self.advance())
      Some(self.parse_char_set())
    }
    Some(40) => {
      ignore(self.advance()) // '('
      let grp_idx : Int32 = if self.peek() == Some(63) &&
        self.pos + 1 < self.len &&
        self.pat[self.pos + 1] == 58 {
        // non-capturing (?:...)
        ignore(self.advance())
        ignore(self.advance())
        0
      } else {
        self.group_count = self.group_count + 1
        self.group_count
      }
      let inner = self.parse_alt()
      if self.peek() == Some(41) {
        ignore(self.advance())
      }
      Some(Group(grp_idx, inner))
    }
    Some(92) => {
      ignore(self.advance())
      match self.advance() {
        None => Some(Class(Literal(92)))
        Some(100) => Some(Class(Digit(true))) // \d
        Some(68) => Some(Class(Digit(false))) // \D
        Some(119) => Some(Class(Word(true))) // \w
        Some(87) => Some(Class(Word(false))) // \W
        Some(115) => Some(Class(Space(true))) // \s
        Some(83) => Some(Class(Space(false))) // \S
        Some(98) => Some(WordBoundary(true)) // \b
        Some(66) => Some(WordBoundary(false)) // \B
        Some(other) => Some(Class(Literal(re_parse_escape_char(other))))
      }
    }
    Some(ch) => {
      ignore(self.advance())
      Some(Class(Literal(ch)))
    }
  }
}

///|
fn ReParser::parse_quantified(self : ReParser) -> ReNode? {
  let base = match self.parse_atom() {
    Some(n) => n
    None => return None
  }
  match self.peek() {
    Some(42) => {
      // '*'
      ignore(self.advance())
      let lazy_q = if self.peek() == Some(63) {
        ignore(self.advance())
        true
      } else {
        false
      }
      Some(Repeat(base, 0, None, lazy_q))
    }
    Some(43) => {
      // '+'
      ignore(self.advance())
      let lazy_q = if self.peek() == Some(63) {
        ignore(self.advance())
        true
      } else {
        false
      }
      Some(Repeat(base, 1, None, lazy_q))
    }
    Some(63) => {
      // '?'
      ignore(self.advance())
      let lazy_q = if self.peek() == Some(63) {
        ignore(self.advance())
        true
      } else {
        false
      }
      Some(Repeat(base, 0, Some(1), lazy_q))
    }
    Some(123) =>
      match self.parse_quantifier_brace() {
        Some((min_n, max_n)) => {
          let lazy_q = if self.peek() == Some(63) {
            ignore(self.advance())
            true
          } else {
            false
          }
          Some(Repeat(base, min_n, max_n, lazy_q))
        }
        None => Some(base)
      }
    _ => Some(base)
  }
}

///|
fn ReParser::parse_seq(self : ReParser) -> ReNode {
  let items : Array[ReNode] = []
  for ;; {
    match self.parse_quantified() {
      Some(n) => items.push(n)
      None => break
    }
  }
  if items.is_empty() {
    Empty
  } else if items.length() == 1 {
    items[0]
  } else {
    Seq(items)
  }
}

///|
fn ReParser::parse_alt(self : ReParser) -> ReNode {
  let branches : Array[ReNode] = [self.parse_seq()]
  while self.peek() == Some(124) {
    ignore(self.advance())
    branches.push(self.parse_seq())
  }
  if branches.length() == 1 {
    branches[0]
  } else {
    Alt(branches)
  }
}

///|
priv struct ReMatchState {
  text : String
  tlen : Int32
  mut steps : Int32
  max_steps : Int32
}

///|
fn clone_groups(groups : Array[(Int32, Int32)?]) -> Array[(Int32, Int32)?] {
  let out : Array[(Int32, Int32)?] = []
  for g in groups {
    out.push(g)
  }
  out
}

///|
fn re_exec_seq(
  state : ReMatchState,
  items : Array[ReNode],
  idx : Int32,
  pos : Int32,
  groups : Array[(Int32, Int32)?],
  cont : (Int32, Array[(Int32, Int32)?]) -> (Int32, Array[(Int32, Int32)?])?,
) -> (Int32, Array[(Int32, Int32)?])? {
  if idx >= items.length() {
    return cont(pos, groups)
  }
  re_exec_node(state, items[idx], pos, groups, (next_pos, next_groups) => {
    re_exec_seq(state, items, idx + 1, next_pos, next_groups, cont)
  })
}

///|
fn re_exec_repeat(
  state : ReMatchState,
  child : ReNode,
  min_n : Int32,
  max_n : Int32?,
  lazy_q : Bool,
  count : Int32,
  pos : Int32,
  groups : Array[(Int32, Int32)?],
  cont : (Int32, Array[(Int32, Int32)?]) -> (Int32, Array[(Int32, Int32)?])?,
) -> (Int32, Array[(Int32, Int32)?])? {
  if state.steps >= state.max_steps {
    return None
  }
  state.steps = state.steps + 1
  let can_more = match max_n {
    Some(m) => count < m
    None => true
  }
  if count < min_n {
    if !can_more {
      return None
    }
    return re_exec_node(state, child, pos, groups, (next_pos, next_groups) => {
      if next_pos == pos && min_n == 0 {
        return None
      }
      re_exec_repeat(
        state,
        child,
        min_n,
        max_n,
        lazy_q,
        count + 1,
        next_pos,
        next_groups,
        cont,
      )
    })
  }
  if lazy_q {
    match cont(pos, groups) {
      Some(res) => return Some(res)
      None => ()
    }
    if !can_more {
      return None
    }
    re_exec_node(state, child, pos, clone_groups(groups), (
      next_pos,
      next_groups,
    ) => {
      if next_pos == pos {
        return None
      }
      re_exec_repeat(
        state,
        child,
        min_n,
        max_n,
        lazy_q,
        count + 1,
        next_pos,
        next_groups,
        cont,
      )
    })
  } else {
    if can_more {
      let greedy_res = re_exec_node(state, child, pos, clone_groups(groups), (
        next_pos,
        next_groups,
      ) => {
        if next_pos == pos {
          return None
        }
        re_exec_repeat(
          state,
          child,
          min_n,
          max_n,
          lazy_q,
          count + 1,
          next_pos,
          next_groups,
          cont,
        )
      })
      if greedy_res is Some(_) {
        return greedy_res
      }
    }
    cont(pos, groups)
  }
}

///|
fn re_exec_node(
  state : ReMatchState,
  node : ReNode,
  pos : Int32,
  groups : Array[(Int32, Int32)?],
  cont : (Int32, Array[(Int32, Int32)?]) -> (Int32, Array[(Int32, Int32)?])?,
) -> (Int32, Array[(Int32, Int32)?])? {
  if state.steps >= state.max_steps {
    return None
  }
  state.steps = state.steps + 1
  match node {
    Empty => cont(pos, groups)
    AnchorStart => if pos == 0 { cont(pos, groups) } else { None }
    AnchorEnd => if pos == state.tlen { cont(pos, groups) } else { None }
    WordBoundary(expect_boundary) => {
      let prev_word = pos > 0 && re_is_word_char(state.text[pos - 1])
      let next_word = pos < state.tlen && re_is_word_char(state.text[pos])
      let is_boundary = prev_word != next_word
      if is_boundary == expect_boundary {
        cont(pos, groups)
      } else {
        None
      }
    }
    Class(cls) =>
      if pos < state.tlen && re_match_class(cls, state.text[pos]) {
        cont(pos + 1, groups)
      } else {
        None
      }
    Seq(items) => re_exec_seq(state, items, 0, pos, groups, cont)
    Alt(branches) => {
      for branch in branches {
        match re_exec_node(state, branch, pos, clone_groups(groups), cont) {
          Some(res) => return Some(res)
          None => ()
        }
      }
      None
    }
    Group(grp_idx, inner) =>
      if grp_idx <= 0 {
        re_exec_node(state, inner, pos, groups, cont)
      } else {
        let start_pos = pos
        re_exec_node(state, inner, pos, groups, (end_pos, next_groups) => {
          let updated = clone_groups(next_groups)
          if grp_idx < updated.length() {
            updated[grp_idx] = Some((start_pos, end_pos))
          }
          cont(end_pos, updated)
        })
      }
    Repeat(child, min_n, max_n, lazy_q) =>
      re_exec_repeat(state, child, min_n, max_n, lazy_q, 0, pos, groups, cont)
  }
}

///|
fn regex_find_match(
  pattern : String,
  text : String,
) -> (Int32, Int32, Array[(Int32, Int32)?])? {
  let parser = ReParser::new(pattern)
  let ast = parser.parse_alt()
  let num_groups = parser.group_count + 1
  let state : ReMatchState = {
    text,
    tlen: text.length(),
    steps: 0,
    max_steps: 200_000,
  }
  for start in 0..<=text.length() {
    let groups : Array[(Int32, Int32)?] = []
    for _ in 0..<num_groups {
      groups.push(None)
    }
    match
      re_exec_node(state, ast, start, groups, (end_pos, fin_groups) => {
        Some((end_pos, fin_groups))
      }) {
      Some((end_pos, fin_groups)) => {
        fin_groups[0] = Some((start, end_pos))
        return Some((start, end_pos, fin_groups))
      }
      None => ()
    }
    // Optimization: if pattern starts with `^`, no need to try start > 0
    if pattern.has_prefix("^") {
      break
    }
  }
  None
}

///|
/// Return `true` if `pattern` matches anywhere in `text`.
fn regex_matches(pattern : String, text : String) -> Bool {
  if pattern.is_empty() {
    return true
  }
  regex_find_match(pattern, text) is Some(_)
}

///|
/// Execute a Hurl-compatible `regex` capture query:
/// returns capture group 1 if present, otherwise returns the full match.
fn regex_capture(pattern : String, text : String) -> String? {
  match regex_find_match(pattern, text) {
    None => None
    Some((start, end_pos, groups)) =>
      if groups.length() > 1 {
        match groups[1] {
          Some((gs, ge)) => Some(text[gs:ge].to_owned())
          None => None
        }
      } else {
        Some(text[start:end_pos].to_owned())
      }
  }
}
