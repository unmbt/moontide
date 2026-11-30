///|
fn parse_dotenv_content(content : String) -> Map[String, String] {
  let out : Map[String, String] = Map([])
  for raw_line in content.split("\n") {
    let line = raw_line.trim().to_owned()
    if line.is_empty() || line.has_prefix("#") {
      continue
    }
    let clean = if line.has_prefix("export ") {
      line[7:].trim().to_owned()
    } else {
      line
    }
    match clean.find("=") {
      Some(eq) => {
        let k = clean[:eq].trim().to_owned()
        let mut v = clean[eq + 1:].trim().to_owned()
        if v.length() >= 2 &&
          (
            (v.has_prefix("\"") && v.has_suffix("\"")) ||
            (v.has_prefix("'") && v.has_suffix("'"))
          ) {
          v = v[1:v.length() - 1].to_owned()
        }
        if !k.is_empty() {
          out[k] = v
        }
      }
      None => ()
    }
  }
  out
}

///|
async fn load_variables(
  global : GlobalOpts,
) -> Result[Map[String, @engine.Value], String] {
  let vars : Map[String, @engine.Value] = Map([])
  match global.env_file {
    Some(path) =>
      match host_read_text(path) {
        Ok(text) =>
          parse_dotenv_content(text).each((k, v) => {
            vars[k] = @engine.Value::Str(v)
          })
        Err(e) => return Err("failed to read env file '\{path}': \{e}")
      }
    None => ()
  }
  for kv in global.vars {
    vars[kv.0] = @engine.Value::Str(kv.1)
  }
  Ok(vars)
}

///|
fn is_safe_relative_path(path : String) -> Bool {
  if path.is_empty() || path.has_prefix("/") || path.has_prefix("\\") {
    return false
  }
  if path.length() >= 2 && path[1] == 58 {
    return false
  }
  for part in path.split("/") {
    let p = part.to_owned()
    if p == ".." {
      return false
    }
    for sub in p.split("\\") {
      if sub.to_owned() == ".." {
        return false
      }
    }
  }
  true
}

///|
/// Preload `file,path;` (body & multipart), `{{csv("path"...)}}`, and `jsonschema "path"`
/// payloads within `--file-root` sandbox (SEC-002).
async fn preload_sandboxed_files(
  doc : @dsl.TideDocument,
  file_root : String?,
  vars : Map[String, @engine.Value],
) -> Result[Unit, String] {
  let root = match file_root {
    Some(r) => r
    None => host_current_dir()
  }
  for rel_path in @dsl.extract_file_ref_paths(doc) {
    if !is_safe_relative_path(rel_path) {
      return Err(
        "SEC-002: file reference '\{rel_path}' rejected (escapes file-root sandbox)",
      )
    }
    let full_path = "\{root}/\{rel_path}"
    match host_read_binary(full_path) {
      Ok(b) => vars["__file:\{rel_path}"] = @engine.Value::Bytes(b)
      Err(e) => return Err("failed to read file body '\{full_path}': \{e}")
    }
  }
  for rel_path in @dsl.extract_csv_paths(doc) {
    if !is_safe_relative_path(rel_path) {
      return Err(
        "SEC-002: csv reference '\{rel_path}' rejected (escapes file-root sandbox)",
      )
    }
    let full_path = "\{root}/\{rel_path}"
    match host_read_text(full_path) {
      Ok(text) => vars["__csv:\{rel_path}"] = @engine.Value::Str(text)
      Err(e) => return Err("failed to read CSV file '\{full_path}': \{e}")
    }
  }
  for rel_path in @dsl.extract_schema_paths(doc) {
    if !is_safe_relative_path(rel_path) {
      return Err(
        "SEC-002: jsonschema path '\{rel_path}' rejected (escapes file-root sandbox)",
      )
    }
    let full_path = "\{root}/\{rel_path}"
    match host_read_text(full_path) {
      Ok(text) => vars["__schema:\{rel_path}"] = @engine.Value::Str(text)
      Err(e) => return Err("failed to read JSON schema '\{full_path}': \{e}")
    }
  }
  Ok(())
}
