///|
fn host_backend_name() -> String {
  "native"
}

///|
async fn host_write_stdout(text : String) -> Unit {
  @stdio.stdout.write(@utf8.encode(text)) catch {
    _ => ()
  }
}

///|
async fn host_write_stderr(text : String) -> Unit {
  @stdio.stderr.write(@utf8.encode(text)) catch {
    _ => ()
  }
}

///|
async fn host_read_text(path : String) -> Result[String, String] {
  Ok(@fs.read_text(path)) catch {
    e => Err("\{Repr(e)}")
  }
}

///|
async fn host_read_binary(path : String) -> Result[Bytes, String] {
  Ok(@fs.read_binary(path)) catch {
    e => Err("\{Repr(e)}")
  }
}

///|
async fn host_write_text(
  path : String,
  content : String,
) -> Result[Unit, String] {
  try {
    @fs.write_text(path, content)
    Ok(())
  } catch {
    e => Err("\{Repr(e)}")
  }
}

///|
fn host_get_env(name : String) -> String? {
  @env.get_env_var(name)
}

///|
fn host_current_dir() -> String {
  @env.current_dir().unwrap_or(".")
}

///|
fn host_is_tty() -> Bool {
  @tui.is_interactive_tty()
}

///|
fn host_create_transport(
  proxy_url : String?,
  max_idle : Int32,
) -> (&@transport.Transport, () -> Unit) {
  let t = @native_http.NativeHttpTransport::new(
    proxy_url?,
    max_idle_per_origin=max_idle,
  )
  (t as &@transport.Transport, () => t.close())
}

///|
async fn host_run_bench(
  doc : @dsl.TideDocument,
  transport : &@transport.Transport,
  opts : @runner.BenchRunOptions,
  use_tui : Bool,
) -> @reporter.BenchReport noraise {
  if use_tui {
    @tui.run_bench_with_tui(doc, transport, opts)
  } else {
    @runner.run_bench_document(doc, transport, opts)
  }
}
