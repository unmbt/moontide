///|
/// Pure MoonBit XML/HTML DOM parser, XPath evaluator, and CSS Selector evaluator
/// for Milestone 2 (`FR-011`) — zero external I/O, target-agnostic across native/wasm-gc/js.

///|
priv struct XmlNode {
  tag : String // "" for text nodes, "#root" for synthetic document root
  attrs : Array[(String, String)]
  text : String // non-empty only for text nodes
  children : Array[XmlNode]
}

///|
fn xml_is_void_html_tag(lower_tag : String) -> Bool {
  match lower_tag {
    "area"
    | "base"
    | "br"
    | "col"
    | "embed"
    | "hr"
    | "img"
    | "input"
    | "link"
    | "meta"
    | "param"
    | "source"
    | "track"
    | "wbr" => true
    _ => false
  }
}

///|
fn xml_decode_entities(s : String) -> String {
  if !s.contains("&") {
    return s
  }
  let buf = StringBuilder()
  let len = s.length()
  let mut i : Int32 = 0
  while i < len {
    if s[i] == 38 {
      // '&'
      let mut semi : Int32 = -1
      let mut j = i + 1
      while j < len && j - i <= 12 {
        if s[j] == 59 {
          semi = j
          break
        }
        j = j + 1
      }
      if semi > i + 1 {
        let ent = s[i + 1:semi].to_owned()
        match ent {
          "amp" => {
            buf.write_char('&')
            i = semi + 1
            continue
          }
          "lt" => {
            buf.write_char('<')
            i = semi + 1
            continue
          }
          "gt" => {
            buf.write_char('>')
            i = semi + 1
            continue
          }
          "quot" => {
            buf.write_char('"')
            i = semi + 1
            continue
          }
          "apos" => {
            buf.write_char('\'')
            i = semi + 1
            continue
          }
          "nbsp" => {
            buf.write_char(' ')
            i = semi + 1
            continue
          }
          _ =>
            if ent.has_prefix("#x") || ent.has_prefix("#X") {
              let hex_part = ent[2:].to_owned()
              let mut code : Int32 = 0
              let mut ok = !hex_part.is_empty()
              for k in 0..<hex_part.length() {
                let c = hex_part[k].to_int()
                let d = if c >= 48 && c <= 57 {
                  c - 48
                } else if c >= 65 && c <= 70 {
                  c - 55
                } else if c >= 97 && c <= 102 {
                  c - 87
                } else {
                  ok = false
                  0
                }
                code = (code << 4) | d
              }
              if ok && code > 0 && code <= 0x10FFFF {
                buf.write_char(code.unsafe_to_char())
                i = semi + 1
                continue
              }
            } else if ent.has_prefix("#") {
              let dec_part = ent[1:].to_owned()
              let code : Int32 = @string.parse_int(dec_part) catch { _ => -1 }
              if code > 0 && code <= 0x10FFFF {
                buf.write_char(code.unsafe_to_char())
                i = semi + 1
                continue
              }
            }
        }
      }
    }
    buf.write_char(s[i].to_int().unsafe_to_char())
    i = i + 1
  }
  buf.to_string()
}

///|
fn xml_is_space(c : UInt16) -> Bool {
  c == 32 || c == 9 || c == 10 || c == 13
}

///|
fn xml_is_name_char(c : UInt16) -> Bool {
  (c >= 65 && c <= 90) ||
  (c >= 97 && c <= 122) ||
  (c >= 48 && c <= 57) ||
  c == 95 ||
  c == 45 ||
  c == 58 ||
  c == 46
}

///|
fn xml_starts_with_at(src : String, pos : Int32, pat : String) -> Bool {
  let plen = pat.length()
  if pos + plen > src.length() {
    return false
  }
  for i in 0..<plen {
    if src[pos + i] != pat[i] {
      return false
    }
  }
  true
}

///|
fn xml_find_from(src : String, from : Int32, pat : String) -> Int32? {
  let len = src.length()
  let plen = pat.length()
  if plen == 0 || from + plen > len {
    return None
  }
  for i in from..<=(len - plen) {
    if xml_starts_with_at(src, i, pat) {
      return Some(i)
    }
  }
  None
}

///|
fn parse_xml_document(src : String, is_html : Bool) -> XmlNode {
  let root : XmlNode = { tag: "#root", attrs: [], text: "", children: [], }
  let stack : Array[XmlNode] = [root]
  let len = src.length()
  let mut i : Int32 = 0
  while i < len {
    if src[i] == 60 {
      // '<'
      if xml_starts_with_at(src, i, "<!--") {
        match xml_find_from(src, i + 4, "-->") {
          Some(end_idx) => i = end_idx + 3
          None => break
        }
        continue
      }
      if xml_starts_with_at(src, i, "<![CDATA[") {
        match xml_find_from(src, i + 9, "]]>") {
          Some(end_idx) => {
            let txt = src[i + 9:end_idx].to_owned()
            let cur = stack[stack.length() - 1]
            cur.children.push({ tag: "", attrs: [], text: txt, children: [], })
            i = end_idx + 3
          }
          None => break
        }
        continue
      }
      if xml_starts_with_at(src, i, "<?") {
        match xml_find_from(src, i + 2, "?>") {
          Some(end_idx) => i = end_idx + 2
          None => break
        }
        continue
      }
      if xml_starts_with_at(src, i, "<!") {
        match xml_find_from(src, i + 2, ">") {
          Some(end_idx) => i = end_idx + 1
          None => break
        }
        continue
      }
      if i + 1 < len && src[i + 1] == 47 {
        // Closing tag `</tag>`
        i = i + 2
        while i < len && xml_is_space(src[i]) {
          i = i + 1
        }
        let name_start = i
        while i < len && xml_is_name_char(src[i]) {
          i = i + 1
        }
        let close_tag = src[name_start:i].to_owned()
        while i < len && src[i] != 62 {
          i = i + 1
        }
        if i < len {
          i = i + 1
        }
        // Pop matching tag from stack (tolerant for HTML)
        let target_cmp = if is_html { close_tag.to_lower() } else { close_tag }
        let mut match_idx : Int32 = -1
        let mut k = stack.length() - 1
        while k >= 1 {
          let st = if is_html { stack[k].tag.to_lower() } else { stack[k].tag }
          if st == target_cmp {
            match_idx = k
            break
          }
          k = k - 1
        }
        if match_idx >= 1 {
          while stack.length() > match_idx {
            ignore(stack.pop())
          }
        }
        continue
      }
      // Opening tag `<tag attr="val" ...>`
      i = i + 1
      let name_start = i
      while i < len && xml_is_name_char(src[i]) {
        i = i + 1
      }
      let tag_name = src[name_start:i].to_owned()
      if tag_name.is_empty() {
        continue
      }
      let attrs : Array[(String, String)] = []
      let mut self_closing = false
      while i < len {
        while i < len && xml_is_space(src[i]) {
          i = i + 1
        }
        if i >= len {
          break
        }
        if src[i] == 62 {
          // '>'
          i = i + 1
          break
        }
        if src[i] == 47 && i + 1 < len && src[i + 1] == 62 {
          // '/>'
          self_closing = true
          i = i + 2
          break
        }
        let ak_start = i
        while i < len && xml_is_name_char(src[i]) {
          i = i + 1
        }
        let attr_key = src[ak_start:i].to_owned()
        if attr_key.is_empty() {
          i = i + 1
          continue
        }
        while i < len && xml_is_space(src[i]) {
          i = i + 1
        }
        let mut attr_val = ""
        if i < len && src[i] == 61 {
          // '='
          i = i + 1
          while i < len && xml_is_space(src[i]) {
            i = i + 1
          }
          if i < len && (src[i] == 34 || src[i] == 39) {
            let quote = src[i]
            i = i + 1
            let av_start = i
            while i < len && src[i] != quote {
              i = i + 1
            }
            attr_val = xml_decode_entities(src[av_start:i].to_owned())
            if i < len {
              i = i + 1
            }
          } else {
            let av_start = i
            while i < len &&
                  !xml_is_space(src[i]) &&
                  src[i] != 62 &&
                  src[i] != 47 {
              i = i + 1
            }
            attr_val = xml_decode_entities(src[av_start:i].to_owned())
          }
        }
        attrs.push((attr_key, attr_val))
      }
      let elem : XmlNode = { tag: tag_name, attrs, text: "", children: [], }
      let parent = stack[stack.length() - 1]
      parent.children.push(elem)
      let is_void = is_html && xml_is_void_html_tag(tag_name.to_lower())
      if !self_closing && !is_void {
        stack.push(elem)
      }
    } else {
      // Text node until next '<'
      let t_start = i
      while i < len && src[i] != 60 {
        i = i + 1
      }
      let raw_txt = xml_decode_entities(src[t_start:i].to_owned())
      if !raw_txt.is_empty() {
        let cur = stack[stack.length() - 1]
        cur.children.push({ tag: "", attrs: [], text: raw_txt, children: [], })
      }
    }
  }
  root
}

///|
fn XmlNode::get_attr(self : XmlNode, name : String, ci : Bool) -> String? {
  let target = if ci { name.to_lower() } else { name }
  for a in self.attrs {
    let k = if ci { a.0.to_lower() } else { a.0 }
    if k == target {
      return Some(a.1)
    }
  }
  None
}

///|
fn XmlNode::inner_text(self : XmlNode) -> String {
  if self.tag.is_empty() {
    return self.text
  }
  let buf = StringBuilder()
  fn walk(n : XmlNode, b : StringBuilder) {
    if n.tag.is_empty() {
      b.write_string(n.text)
    } else {
      for ch in n.children {
        walk(ch, b)
      }
    }
  }
  walk(self, buf)
  buf.to_string()
}

///|
fn XmlNode::direct_text(self : XmlNode) -> String {
  let buf = StringBuilder()
  for ch in self.children {
    if ch.tag.is_empty() {
      buf.write_string(ch.text)
    }
  }
  buf.to_string()
}

///|
fn XmlNode::collect_descendants(self : XmlNode, out : Array[XmlNode]) -> Unit {
  for ch in self.children {
    if !ch.tag.is_empty() {
      out.push(ch)
      ch.collect_descendants(out)
    }
  }
}

///|
fn xml_normalize_space(s : String) -> String {
  let buf = StringBuilder()
  let mut in_ws = true
  for i in 0..<s.length() {
    let c = s[i]
    if xml_is_space(c) {
      in_ws = true
    } else {
      if in_ws && buf.to_string().length() > 0 {
        buf.write_char(' ')
      }
      in_ws = false
      buf.write_char(c.to_int().unsafe_to_char())
    }
  }
  buf.to_string()
}

// --- XPath Evaluator ---

///|
priv enum XPathResult {
  Nodes(Array[XmlNode])
  Strings(Array[String])
}

///|
fn xpath_strip_quotes(s : String) -> String {
  let t = s.trim().to_owned()
  if t.length() >= 2 &&
    (
      (t.has_prefix("\"") && t.has_suffix("\"")) ||
      (t.has_prefix("'") && t.has_suffix("'"))
    ) {
    t[1:t.length() - 1].to_owned()
  } else {
    t
  }
}

///|
/// Split XPath expression by `/` respecting `[...]` and quotes, returning `(recursive, segment)`.
fn xpath_split_steps(expr : String) -> Array[(Bool, String)] {
  let steps : Array[(Bool, String)] = []
  let s = expr.trim().to_owned()
  let len = s.length()
  let mut i : Int32 = 0
  while i < len {
    let mut recursive = false
    if s[i] == 47 {
      // '/'
      i = i + 1
      if i < len && s[i] == 47 {
        recursive = true
        i = i + 1
      }
    }
    let start = i
    let mut bracket_depth : Int32 = 0
    let mut paren_depth : Int32 = 0
    let mut quote : UInt16 = 0
    while i < len {
      let c = s[i]
      if quote != 0 {
        if c == quote {
          quote = 0
        }
      } else if c == 34 || c == 39 {
        quote = c
      } else if c == 91 {
        bracket_depth = bracket_depth + 1
      } else if c == 93 && bracket_depth > 0 {
        bracket_depth = bracket_depth - 1
      } else if c == 40 {
        paren_depth = paren_depth + 1
      } else if c == 41 && paren_depth > 0 {
        paren_depth = paren_depth - 1
      } else if c == 47 && bracket_depth == 0 && paren_depth == 0 {
        break
      }
      i = i + 1
    }
    let seg = s[start:i].trim().to_owned()
    if !seg.is_empty() {
      steps.push((recursive, seg))
    }
  }
  steps
}

///|
fn xpath_eval_predicate(
  node : XmlNode,
  pos_1based : Int32,
  total : Int32,
  pred : String,
  ci : Bool,
) -> Bool {
  let p = pred.trim().to_owned()
  if p.is_empty() {
    return true
  }
  if p == "last()" {
    return pos_1based == total
  }
  // Numeric 1-based position predicate `[1]`, `[2]`
  let parsed_idx : Int32? = Some(@string.parse_int(p)) catch { _ => None }
  match parsed_idx {
    Some(n) => return pos_1based == n
    None => ()
  }
  // `contains(lhs, rhs)`
  if p.has_prefix("contains(") && p.has_suffix(")") {
    let inner = p[9:p.length() - 1].to_owned()
    match inner.find(",") {
      Some(comma) => {
        let lhs = inner[:comma].trim().to_owned()
        let rhs = xpath_strip_quotes(inner[comma + 1:].to_owned())
        let actual = if lhs.has_prefix("@") {
          node.get_attr(lhs[1:].to_owned(), ci).unwrap_or("")
        } else if lhs == "text()" || lhs == "." {
          node.inner_text()
        } else {
          ""
        }
        return actual.contains(rhs)
      }
      None => return false
    }
  }
  // Equality predicate `@attr='val'` / `text()='val'` / `child='val'`
  match p.find("=") {
    Some(eq) => {
      let lhs = p[:eq].trim().to_owned()
      let rhs = xpath_strip_quotes(p[eq + 1:].to_owned())
      if lhs.has_prefix("@") {
        let attr_name = lhs[1:].to_owned()
        match node.get_attr(attr_name, ci) {
          Some(v) => v == rhs
          None => false
        }
      } else if lhs == "text()" || lhs == "." {
        node.inner_text().trim().to_owned() == rhs
      } else {
        for ch in node.children {
          if !ch.tag.is_empty() {
            let ct = if ci { ch.tag.to_lower() } else { ch.tag }
            let lt = if ci { lhs.to_lower() } else { lhs }
            if ct == lt && ch.inner_text().trim().to_owned() == rhs {
              return true
            }
          }
        }
        false
      }
    }
    None =>
      if p.has_prefix("@") {
        node.get_attr(p[1:].to_owned(), ci) is Some(_)
      } else {
        // Child element existence
        for ch in node.children {
          if !ch.tag.is_empty() {
            let ct = if ci { ch.tag.to_lower() } else { ch.tag }
            let pt = if ci { p.to_lower() } else { p }
            if ct == pt {
              return true
            }
          }
        }
        false
      }
  }
}

///|
fn xpath_eval_path(doc : XmlNode, expr : String, ci : Bool) -> XPathResult {
  let steps = xpath_split_steps(expr)
  let mut cur_nodes : Array[XmlNode] = [doc]
  for step_idx, step in steps {
    let (recursive, seg) = step
    if seg == "text()" {
      let texts : Array[String] = []
      for n in cur_nodes {
        let t = n.direct_text()
        if !t.is_empty() {
          texts.push(t)
        }
      }
      return Strings(texts)
    }
    if seg.has_prefix("@") {
      let attr_name = seg[1:].to_owned()
      let vals : Array[String] = []
      let sources = if recursive {
        let all : Array[XmlNode] = []
        for n in cur_nodes {
          n.collect_descendants(all)
        }
        all
      } else {
        cur_nodes
      }
      for n in sources {
        match n.get_attr(attr_name, ci) {
          Some(v) => vals.push(v)
          None => ()
        }
      }
      return Strings(vals)
    }
    if seg == "." {
      continue
    }
    // Split tag name and optional `[pred1][pred2]` predicates
    let preds : Array[String] = []
    let tag_part = match seg.find("[") {
      None => seg
      Some(first_br) => {
        let mut p_idx = first_br
        while p_idx < seg.length() && seg[p_idx] == 91 {
          let mut depth : Int32 = 0
          let mut end_br = p_idx
          while end_br < seg.length() {
            if seg[end_br] == 91 {
              depth = depth + 1
            } else if seg[end_br] == 93 {
              depth = depth - 1
              if depth == 0 {
                break
              }
            }
            end_br = end_br + 1
          }
          if end_br > p_idx + 1 {
            preds.push(seg[p_idx + 1:end_br].to_owned())
          }
          p_idx = end_br + 1
        }
        seg[:first_br].trim().to_owned()
      }
    }
    let next_nodes : Array[XmlNode] = []
    let want_tag = if ci { tag_part.to_lower() } else { tag_part }
    for n in cur_nodes {
      let candidates : Array[XmlNode] = []
      if recursive {
        n.collect_descendants(candidates)
      } else {
        for ch in n.children {
          if !ch.tag.is_empty() {
            candidates.push(ch)
          }
        }
      }
      let tag_matched : Array[XmlNode] = []
      for c in candidates {
        let ct = if ci { c.tag.to_lower() } else { c.tag }
        if want_tag == "*" || ct == want_tag {
          tag_matched.push(c)
        }
      }
      // Apply predicates sequentially
      let mut filtered = tag_matched
      for pred in preds {
        let after : Array[XmlNode] = []
        let total = filtered.length()
        for idx, cand in filtered {
          if xpath_eval_predicate(cand, idx + 1, total, pred, ci) {
            after.push(cand)
          }
        }
        filtered = after
      }
      for m in filtered {
        next_nodes.push(m)
      }
    }
    cur_nodes = next_nodes
    ignore(step_idx)
  }
  Nodes(cur_nodes)
}

///|
fn eval_xpath_raw(doc : XmlNode, expr : String, ci : Bool) -> Value? {
  let e = expr.trim().to_owned()
  if e.is_empty() {
    return None
  }
  // Function wrappers: string(...), count(...), normalize-space(...), boolean(...), number(...), name(...)
  if e.has_prefix("string(") && e.has_suffix(")") {
    let inner = e[7:e.length() - 1].trim().to_owned()
    match xpath_eval_path(doc, inner, ci) {
      Nodes(ns) =>
        if ns.is_empty() {
          Some(Str(""))
        } else {
          Some(Str(ns[0].inner_text()))
        }
      Strings(ss) =>
        if ss.is_empty() {
          Some(Str(""))
        } else {
          Some(Str(ss[0]))
        }
    }
  } else if e.has_prefix("normalize-space(") && e.has_suffix(")") {
    let inner = e[16:e.length() - 1].trim().to_owned()
    match eval_xpath_raw(doc, "string(\{inner})", ci) {
      Some(Str(s)) => Some(Str(xml_normalize_space(s)))
      other => other
    }
  } else if e.has_prefix("count(") && e.has_suffix(")") {
    let inner = e[6:e.length() - 1].trim().to_owned()
    match xpath_eval_path(doc, inner, ci) {
      Nodes(ns) => Some(Int(ns.length().to_int64()))
      Strings(ss) => Some(Int(ss.length().to_int64()))
    }
  } else if e.has_prefix("boolean(") && e.has_suffix(")") {
    let inner = e[8:e.length() - 1].trim().to_owned()
    match xpath_eval_path(doc, inner, ci) {
      Nodes(ns) => Some(Bool(!ns.is_empty()))
      Strings(ss) => Some(Bool(!ss.is_empty() && !ss[0].is_empty()))
    }
  } else if e.has_prefix("number(") && e.has_suffix(")") {
    let inner = e[7:e.length() - 1].trim().to_owned()
    match eval_xpath_raw(doc, "string(\{inner})", ci) {
      Some(Str(s)) => {
        let trimmed = s.trim().to_owned()
        let as_int : Int64? = Some(@string.parse_int64(trimmed)) catch {
          _ => None
        }
        match as_int {
          Some(n) => Some(Int(n))
          None => {
            let as_f : Double? = Some(@string.parse_double(trimmed)) catch {
              _ => None
            }
            match as_f {
              Some(f) => Some(Float(f))
              None => None
            }
          }
        }
      }
      _ => None
    }
  } else if e.has_prefix("name(") && e.has_suffix(")") {
    let inner = e[5:e.length() - 1].trim().to_owned()
    match xpath_eval_path(doc, inner, ci) {
      Nodes(ns) if !ns.is_empty() => Some(Str(ns[0].tag))
      _ => None
    }
  } else {
    match xpath_eval_path(doc, e, ci) {
      Strings(ss) =>
        if ss.is_empty() {
          None
        } else if ss.length() == 1 {
          Some(Str(ss[0]))
        } else {
          let arr : Array[Json] = []
          for s in ss {
            arr.push(Json::string(s))
          }
          Some(Json(Json::array(arr)))
        }
      Nodes(ns) =>
        if ns.is_empty() {
          None
        } else if ns.length() == 1 {
          Some(Str(ns[0].inner_text()))
        } else {
          let arr : Array[Json] = []
          for n in ns {
            arr.push(Json::string(n.inner_text()))
          }
          Some(Json(Json::array(arr)))
        }
    }
  }
}

// --- CSS Selector Evaluator ---

///|
priv enum CssAttrOp {
  Exists
  Eq(String)
  StartsWith(String)
  EndsWith(String)
  Contains(String)
  WordMatch(String)
}

///|
priv struct CssSimpleSelector {
  tag : String? // None or Some("*") matches any tag
  id : String?
  classes : Array[String]
  attrs : Array[(String, CssAttrOp)]
  nth_child : Int32? // 1-based; -1 = last-child
}

///|
fn parse_css_simple(raw : String) -> CssSimpleSelector {
  let s = raw.trim().to_owned()
  let len = s.length()
  let mut i : Int32 = 0
  let mut tag : String? = None
  let mut id : String? = None
  let classes : Array[String] = []
  let attrs : Array[(String, CssAttrOp)] = []
  let mut nth_child : Int32? = None
  // Optional leading tag name or '*'
  if i < len && s[i] == 42 {
    tag = Some("*")
    i = i + 1
  } else if i < len && s[i] != 35 && s[i] != 46 && s[i] != 91 && s[i] != 58 {
    let start = i
    while i < len && s[i] != 35 && s[i] != 46 && s[i] != 91 && s[i] != 58 {
      i = i + 1
    }
    tag = Some(s[start:i].to_owned().to_lower())
  }
  while i < len {
    let c = s[i]
    if c == 35 {
      // '#id'
      i = i + 1
      let start = i
      while i < len && s[i] != 35 && s[i] != 46 && s[i] != 91 && s[i] != 58 {
        i = i + 1
      }
      id = Some(s[start:i].to_owned())
    } else if c == 46 {
      // '.class'
      i = i + 1
      let start = i
      while i < len && s[i] != 35 && s[i] != 46 && s[i] != 91 && s[i] != 58 {
        i = i + 1
      }
      classes.push(s[start:i].to_owned())
    } else if c == 91 {
      // '[attr...]'
      i = i + 1
      let start = i
      let mut quote : UInt16 = 0
      while i < len {
        if quote != 0 {
          if s[i] == quote {
            quote = 0
          }
        } else if s[i] == 34 || s[i] == 39 {
          quote = s[i]
        } else if s[i] == 93 {
          break
        }
        i = i + 1
      }
      let inner = s[start:i].trim().to_owned()
      if i < len && s[i] == 93 {
        i = i + 1
      }
      match inner.find("=") {
        None => attrs.push((inner.to_lower(), Exists))
        Some(eq) => {
          let val = xpath_strip_quotes(inner[eq + 1:].to_owned())
          if eq > 0 && inner[eq - 1] == 94 {
            attrs.push(
              (inner[:eq - 1].trim().to_owned().to_lower(), StartsWith(val)),
            )
          } else if eq > 0 && inner[eq - 1] == 36 {
            attrs.push(
              (inner[:eq - 1].trim().to_owned().to_lower(), EndsWith(val)),
            )
          } else if eq > 0 && inner[eq - 1] == 42 {
            attrs.push(
              (inner[:eq - 1].trim().to_owned().to_lower(), Contains(val)),
            )
          } else if eq > 0 && inner[eq - 1] == 126 {
            attrs.push(
              (inner[:eq - 1].trim().to_owned().to_lower(), WordMatch(val)),
            )
          } else {
            attrs.push((inner[:eq].trim().to_owned().to_lower(), Eq(val)))
          }
        }
      }
    } else if c == 58 {
      // ':pseudo'
      i = i + 1
      let start = i
      while i < len && s[i] != 35 && s[i] != 46 && s[i] != 91 && s[i] != 58 {
        i = i + 1
      }
      let pseudo = s[start:i].to_owned()
      if pseudo == "first-child" {
        nth_child = Some(1)
      } else if pseudo == "last-child" {
        nth_child = Some(-1)
      } else if pseudo.has_prefix("nth-child(") && pseudo.has_suffix(")") {
        let num_s = pseudo[10:pseudo.length() - 1].trim().to_owned()
        let n : Int32? = Some(@string.parse_int(num_s)) catch { _ => None }
        nth_child = n
      }
    } else {
      i = i + 1
    }
  }
  { tag, id, classes, attrs, nth_child, }
}

///|
fn css_matches_simple(
  node : XmlNode,
  sel : CssSimpleSelector,
  child_pos_1based : Int32,
  sibling_count : Int32,
) -> Bool {
  if node.tag.is_empty() || node.tag == "#root" {
    return false
  }
  match sel.tag {
    Some("*") | None => ()
    Some(t) => if node.tag.to_lower() != t { return false }
  }
  match sel.id {
    None => ()
    Some(want_id) =>
      match node.get_attr("id", true) {
        Some(actual_id) if actual_id == want_id => ()
        _ => return false
      }
  }
  if !sel.classes.is_empty() {
    let cls_str = node.get_attr("class", true).unwrap_or("")
    let cls_tokens : Array[String] = []
    for part in cls_str.split(" ") {
      let t = part.trim().to_owned()
      if !t.is_empty() {
        cls_tokens.push(t)
      }
    }
    for req_cls in sel.classes {
      if !cls_tokens.contains(req_cls) {
        return false
      }
    }
  }
  for attr_rule in sel.attrs {
    let (aname, op) = attr_rule
    match node.get_attr(aname, true) {
      None => return false
      Some(aval) =>
        match op {
          Exists => ()
          Eq(v) => if aval != v { return false }
          StartsWith(v) => if !aval.has_prefix(v) { return false }
          EndsWith(v) => if !aval.has_suffix(v) { return false }
          Contains(v) => if !aval.contains(v) { return false }
          WordMatch(v) => {
            let mut found = false
            for w in aval.split(" ") {
              if w.trim().to_owned() == v {
                found = true
                break
              }
            }
            if !found {
              return false
            }
          }
        }
    }
  }
  match sel.nth_child {
    None => ()
    Some(-1) => if child_pos_1based != sibling_count { return false }
    Some(n) => if child_pos_1based != n { return false }
  }
  true
}

///|
/// Tokenize a single CSS selector chain into `(combinator, simple_selector)` pairs.
/// Combinators: ' ' (descendant), '>' (direct child), '+' (adjacent sibling), '~' (general sibling).
fn tokenize_css_chain(chain : String) -> Array[(Char, CssSimpleSelector)] {
  let out : Array[(Char, CssSimpleSelector)] = []
  let s = chain.trim().to_owned()
  let len = s.length()
  let mut i : Int32 = 0
  let mut pending_comb = ' '
  while i < len {
    while i < len && xml_is_space(s[i]) {
      i = i + 1
    }
    if i >= len {
      break
    }
    if s[i] == 62 {
      // '>'
      pending_comb = '>'
      i = i + 1
      continue
    } else if s[i] == 43 {
      // '+'
      pending_comb = '+'
      i = i + 1
      continue
    } else if s[i] == 126 {
      // '~'
      pending_comb = '~'
      i = i + 1
      continue
    }
    let start = i
    let mut bracket : Int32 = 0
    let mut paren : Int32 = 0
    let mut quote : UInt16 = 0
    while i < len {
      let c = s[i]
      if quote != 0 {
        if c == quote {
          quote = 0
        }
      } else if c == 34 || c == 39 {
        quote = c
      } else if c == 91 {
        bracket = bracket + 1
      } else if c == 93 && bracket > 0 {
        bracket = bracket - 1
      } else if c == 40 {
        paren = paren + 1
      } else if c == 41 && paren > 0 {
        paren = paren - 1
      } else if bracket == 0 &&
        paren == 0 &&
        (xml_is_space(c) || c == 62 || c == 43 || c == 126) {
        break
      }
      i = i + 1
    }
    let part = s[start:i].trim().to_owned()
    if !part.is_empty() {
      out.push((pending_comb, parse_css_simple(part)))
      pending_comb = ' '
    }
  }
  out
}

///|
fn css_collect_elem_children(
  parent : XmlNode,
) -> Array[(XmlNode, Int32, Int32)] {
  let elems : Array[XmlNode] = []
  for ch in parent.children {
    if !ch.tag.is_empty() {
      elems.push(ch)
    }
  }
  let total = elems.length()
  let out : Array[(XmlNode, Int32, Int32)] = []
  for i, el in elems {
    out.push((el, i + 1, total))
  }
  out
}

///|
fn eval_css_chain(doc : XmlNode, chain : String) -> Array[XmlNode] {
  let parts = tokenize_css_chain(chain)
  if parts.is_empty() {
    return []
  }
  // Keep `(parent, node, 1-based pos, sibling total)` for sibling combinators
  let mut current : Array[(XmlNode, XmlNode, Int32, Int32)] = [(doc, doc, 1, 1)]
  for step_idx, part in parts {
    let (comb, sel) = part
    let next : Array[(XmlNode, XmlNode, Int32, Int32)] = []
    for cur in current {
      let (parent, node, pos, _) = cur
      if step_idx == 0 || comb == ' ' {
        // Descendant search under `node`
        fn search_desc(
          p : XmlNode,
          s : CssSimpleSelector,
          acc : Array[(XmlNode, XmlNode, Int32, Int32)],
        ) {
          for ch in css_collect_elem_children(p) {
            if css_matches_simple(ch.0, s, ch.1, ch.2) {
              acc.push((p, ch.0, ch.1, ch.2))
            }
            search_desc(ch.0, s, acc)
          }
        }
        search_desc(node, sel, next)
      } else if comb == '>' {
        for ch in css_collect_elem_children(node) {
          if css_matches_simple(ch.0, sel, ch.1, ch.2) {
            next.push((node, ch.0, ch.1, ch.2))
          }
        }
      } else if comb == '+' {
        for ch in css_collect_elem_children(parent) {
          if ch.1 == pos + 1 && css_matches_simple(ch.0, sel, ch.1, ch.2) {
            next.push((parent, ch.0, ch.1, ch.2))
          }
        }
      } else if comb == '~' {
        for ch in css_collect_elem_children(parent) {
          if ch.1 > pos && css_matches_simple(ch.0, sel, ch.1, ch.2) {
            next.push((parent, ch.0, ch.1, ch.2))
          }
        }
      }
    }
    current = next
  }
  let res : Array[XmlNode] = []
  for item in current {
    res.push(item.1)
  }
  res
}

///|
fn eval_css_query(doc : XmlNode, raw_expr : String) -> Value? {
  let (selector_expr, attr_name) : (String, String?) = match
    raw_expr.find("\u0000attr=") {
    Some(idx) =>
      (raw_expr[:idx].to_owned(), Some(raw_expr[idx + 6:].to_owned()))
    None => (raw_expr, None)
  }
  let matched : Array[XmlNode] = []
  for branch in selector_expr.split(",") {
    let b = branch.trim().to_owned()
    if !b.is_empty() {
      for n in eval_css_chain(doc, b) {
        matched.push(n)
      }
    }
  }
  if matched.is_empty() {
    return None
  }
  match attr_name {
    Some(aname) => {
      let vals : Array[String] = []
      for n in matched {
        match n.get_attr(aname, true) {
          Some(v) => vals.push(v)
          None => ()
        }
      }
      if vals.is_empty() {
        None
      } else if vals.length() == 1 {
        Some(Str(vals[0]))
      } else {
        let arr : Array[Json] = []
        for v in vals {
          arr.push(Json::string(v))
        }
        Some(Json(Json::array(arr)))
      }
    }
    None =>
      if matched.length() == 1 {
        Some(Str(matched[0].inner_text()))
      } else {
        let arr : Array[Json] = []
        for n in matched {
          arr.push(Json::string(n.inner_text()))
        }
        Some(Json(Json::array(arr)))
      }
  }
}
