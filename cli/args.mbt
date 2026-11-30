///|
priv enum ColorMode {
  Auto
  Always
  Never
}

///|
priv enum OutputFormat {
  Human
  Json
}

///|
priv enum RateDistribution {
  Const
  Poisson
}

///|
priv struct GlobalOpts {
  mut verbose : Bool
  mut very_verbose : Bool
  vars : Array[(String, String)]
  mut env_file : String?
  mut file_root : String?
  mut color : ColorMode
}

///|
priv enum Command {
  Help
  Version
  Check(files~ : Array[String], output~ : OutputFormat, global~ : GlobalOpts)
  Fmt(
    files~ : Array[String],
    write~ : Bool,
    check~ : Bool,
    global~ : GlobalOpts,
  )
  Test(
    files~ : Array[String],
    jobs~ : Int32,
    fail_fast~ : Bool,
    retry~ : Int32,
    retry_interval_ms~ : Int64,
    max_time_ms~ : Int64,
    location~ : Bool,
    insecure~ : Bool,
    proxy~ : String?,
    dry_run~ : Bool,
    report_json~ : String?,
    report_junit~ : String?,
    global~ : GlobalOpts,
  )
  Bench(
    target~ : String,
    concurrency~ : Int32?,
    duration_ms~ : Int64?,
    requests~ : Int64?,
    rate_per_sec~ : Double?,
    rate_distribution~ : RateDistribution,
    warmup_ms~ : Int64?,
    assert_enabled~ : Bool?,
    thresholds~ : Array[String],
    http_method~ : String,
    headers~ : Array[(String, String)],
    data~ : String?,
    location~ : Bool,
    insecure~ : Bool,
    proxy~ : String?,
    no_tui~ : Bool,
    report_json~ : String?,
    global~ : GlobalOpts,
  )
}

///|
fn default_global_opts() -> GlobalOpts {
  {
    verbose: false,
    very_verbose: false,
    vars: [],
    env_file: None,
    file_root: None,
    color: Auto,
  }
}

///|
fn parse_kv_arg(s : String, sep : String) -> (String, String)? {
  match s.find(sep) {
    Some(idx) => {
      let k = s[:idx].trim().to_owned()
      let v = s[idx + sep.length():].to_owned()
      if k.is_empty() {
        None
      } else {
        Some((k, v))
      }
    }
    None => None
  }
}

///|
fn parse_count_arg(raw : String) -> Int64? {
  let s = raw.trim().to_owned()
  if s.is_empty() {
    return None
  }
  if s.has_suffix("k") || s.has_suffix("K") {
    let v : Double = @string.parse_double(s[:s.length() - 1]) catch {
      _ => return None
    }
    Some((v * 1000.0).to_int64())
  } else if s.has_suffix("m") || s.has_suffix("M") {
    let v : Double = @string.parse_double(s[:s.length() - 1]) catch {
      _ => return None
    }
    Some((v * 1_000_000.0).to_int64())
  } else {
    let v : Int64 = @string.parse_int64(s) catch { _ => return None }
    Some(v)
  }
}

///|
fn try_parse_global_flag(
  args : Array[String],
  i : Int32,
  g : GlobalOpts,
) -> Result[Int32?, String] {
  let arg = args[i]
  match arg {
    "-v" | "--verbose" => {
      g.verbose = true
      Ok(Some(i + 1))
    }
    "--very-verbose" => {
      g.verbose = true
      g.very_verbose = true
      Ok(Some(i + 1))
    }
    "--var" | "--variable" => {
      if i + 1 >= args.length() {
        return Err("missing value for '\{arg}' (expected KEY=VALUE)")
      }
      match parse_kv_arg(args[i + 1], "=") {
        Some(kv) => {
          g.vars.push(kv)
          Ok(Some(i + 2))
        }
        None => Err("invalid variable '\{args[i + 1]}' (expected KEY=VALUE)")
      }
    }
    "--env-file" => {
      if i + 1 >= args.length() {
        return Err("missing path for '--env-file'")
      }
      g.env_file = Some(args[i + 1])
      Ok(Some(i + 2))
    }
    "--file-root" => {
      if i + 1 >= args.length() {
        return Err("missing directory for '--file-root'")
      }
      g.file_root = Some(args[i + 1])
      Ok(Some(i + 2))
    }
    "--color" => {
      if i + 1 >= args.length() {
        return Err("missing value for '--color' (auto|always|never)")
      }
      match args[i + 1] {
        "auto" => g.color = Auto
        "always" => g.color = Always
        "never" => g.color = Never
        other =>
          return Err(
            "invalid color mode '\{other}' (expected auto|always|never)",
          )
      }
      Ok(Some(i + 2))
    }
    _ => Ok(None)
  }
}

///|
fn parse_cli_args(args : Array[String]) -> Result[Command, String] {
  if args.is_empty() {
    return Ok(Help)
  }
  let g = default_global_opts()
  let mut idx : Int32 = 0
  // Consume leading global flags before subcommand
  while idx < args.length() {
    let a = args[idx]
    if a == "-h" || a == "--help" {
      return Ok(Help)
    }
    if a == "-V" || a == "--version" {
      return Ok(Version)
    }
    match try_parse_global_flag(args, idx, g) {
      Ok(Some(next_i)) => idx = next_i
      Ok(None) => break
      Err(e) => return Err(e)
    }
  }
  if idx >= args.length() {
    return Ok(Help)
  }
  let sub = args[idx]
  idx = idx + 1
  match sub {
    "help" => Ok(Help)
    "check" => {
      let files : Array[String] = []
      let mut output : OutputFormat = Human
      while idx < args.length() {
        let a = args[idx]
        if a == "-h" || a == "--help" {
          return Ok(Help)
        }
        match try_parse_global_flag(args, idx, g) {
          Ok(Some(next_i)) => {
            idx = next_i
            continue
          }
          Err(e) => return Err(e)
          Ok(None) => ()
        }
        match a {
          "--strict-vars" => idx = idx + 1
          "--output" => {
            if idx + 1 >= args.length() {
              return Err("missing value for '--output' (human|json)")
            }
            match args[idx + 1] {
              "human" => output = Human
              "json" => output = Json
              other => return Err("invalid output format '\{other}'")
            }
            idx = idx + 2
          }
          _ =>
            if a.has_prefix("-") {
              return Err("unknown option '\{a}' for 'check'")
            } else {
              files.push(a)
              idx = idx + 1
            }
        }
      }
      if files.is_empty() {
        return Err("'moontide check' requires at least one file path")
      }
      Ok(Check(files~, output~, global=g))
    }
    "fmt" => {
      let files : Array[String] = []
      let mut write = false
      let mut check = false
      while idx < args.length() {
        let a = args[idx]
        if a == "-h" || a == "--help" {
          return Ok(Help)
        }
        match try_parse_global_flag(args, idx, g) {
          Ok(Some(next_i)) => {
            idx = next_i
            continue
          }
          Err(e) => return Err(e)
          Ok(None) => ()
        }
        match a {
          "--write" | "-w" => {
            write = true
            idx = idx + 1
          }
          "--check" => {
            check = true
            idx = idx + 1
          }
          _ =>
            if a.has_prefix("-") {
              return Err("unknown option '\{a}' for 'fmt'")
            } else {
              files.push(a)
              idx = idx + 1
            }
        }
      }
      if files.is_empty() {
        return Err("'moontide fmt' requires at least one file path")
      }
      Ok(Fmt(files~, write~, check~, global=g))
    }
    "test" => {
      let files : Array[String] = []
      let mut jobs : Int32 = 1
      let mut fail_fast = false
      let mut retry : Int32 = 0
      let mut retry_interval_ms : Int64 = 1_000L
      let mut max_time_ms : Int64 = 30_000L
      let mut location = false
      let mut insecure = false
      let mut proxy : String? = None
      let mut dry_run = false
      let mut report_json : String? = None
      let mut report_junit : String? = None
      while idx < args.length() {
        let a = args[idx]
        if a == "-h" || a == "--help" {
          return Ok(Help)
        }
        match try_parse_global_flag(args, idx, g) {
          Ok(Some(next_i)) => {
            idx = next_i
            continue
          }
          Err(e) => return Err(e)
          Ok(None) => ()
        }
        match a {
          "--fail-fast" => {
            fail_fast = true
            idx = idx + 1
          }
          "-L" | "--location" => {
            location = true
            idx = idx + 1
          }
          "-k" | "--insecure" => {
            insecure = true
            idx = idx + 1
          }
          "--dry-run" => {
            dry_run = true
            idx = idx + 1
          }
          "-j" | "--jobs" => {
            if idx + 1 >= args.length() {
              return Err("missing value for '\{a}'")
            }
            let j : Int32 = @string.parse_int(args[idx + 1]) catch {
              _ => return Err("invalid integer for '\{a}': '\{args[idx + 1]}'")
            }
            if j <= 0 {
              return Err("'\{a}' must be > 0")
            }
            jobs = j
            idx = idx + 2
          }
          "--retry" => {
            if idx + 1 >= args.length() {
              return Err("missing value for '--retry'")
            }
            let r : Int32 = @string.parse_int(args[idx + 1]) catch {
              _ => return Err("invalid retry count '\{args[idx + 1]}'")
            }
            retry = r
            idx = idx + 2
          }
          "--retry-interval" => {
            if idx + 1 >= args.length() {
              return Err("missing duration for '--retry-interval'")
            }
            match @dsl.parse_duration_ms(args[idx + 1]) {
              Some(ms) => retry_interval_ms = ms
              None => return Err("invalid retry-interval '\{args[idx + 1]}'")
            }
            idx = idx + 2
          }
          "--connect-timeout" | "--max-time" => {
            if idx + 1 >= args.length() {
              return Err("missing duration for '\{a}'")
            }
            match @dsl.parse_duration_ms(args[idx + 1]) {
              Some(ms) => max_time_ms = ms
              None => return Err("invalid duration '\{args[idx + 1]}'")
            }
            idx = idx + 2
          }
          "--proxy" => {
            if idx + 1 >= args.length() {
              return Err("missing URL for '--proxy'")
            }
            proxy = Some(args[idx + 1])
            idx = idx + 2
          }
          "--report-json" => {
            if idx + 1 >= args.length() {
              return Err("missing path for '--report-json'")
            }
            report_json = Some(args[idx + 1])
            idx = idx + 2
          }
          "--report-junit" => {
            if idx + 1 >= args.length() {
              return Err("missing path for '--report-junit'")
            }
            report_junit = Some(args[idx + 1])
            idx = idx + 2
          }
          _ =>
            if a.has_prefix("-") {
              return Err("unknown option '\{a}' for 'test'")
            } else {
              files.push(a)
              idx = idx + 1
            }
        }
      }
      if files.is_empty() {
        return Err("'moontide test' requires at least one file path")
      }
      Ok(
        Test(
          files~,
          jobs~,
          fail_fast~,
          retry~,
          retry_interval_ms~,
          max_time_ms~,
          location~,
          insecure~,
          proxy~,
          dry_run~,
          report_json~,
          report_junit~,
          global=g,
        ),
      )
    }
    "bench" => {
      let mut target : String? = None
      let mut concurrency : Int32? = None
      let mut duration_ms : Int64? = None
      let mut requests : Int64? = None
      let mut rate_per_sec : Double? = None
      let mut rate_distribution : RateDistribution = Const
      let mut warmup_ms : Int64? = None
      let mut assert_enabled : Bool? = None
      let thresholds : Array[String] = []
      let mut http_method = "GET"
      let headers : Array[(String, String)] = []
      let mut data : String? = None
      let mut location = false
      let mut insecure = false
      let mut proxy : String? = None
      let mut no_tui = false
      let mut report_json : String? = None
      while idx < args.length() {
        let a = args[idx]
        if a == "-h" || a == "--help" {
          return Ok(Help)
        }
        match try_parse_global_flag(args, idx, g) {
          Ok(Some(next_i)) => {
            idx = next_i
            continue
          }
          Err(e) => return Err(e)
          Ok(None) => ()
        }
        match a {
          "--no-tui" => {
            no_tui = true
            idx = idx + 1
          }
          "-q" | "--rate" => {
            if idx + 1 >= args.length() {
              return Err("missing rate for '\{a}' (e.g. 500 or 500/s)")
            }
            match @dsl.parse_rate_per_sec(args[idx + 1]) {
              Some(r) if r > 0.0 => rate_per_sec = Some(r)
              _ => return Err("invalid rate '\{args[idx + 1]}'")
            }
            idx = idx + 2
          }
          "--rate-distribution" => {
            if idx + 1 >= args.length() {
              return Err(
                "missing value for '--rate-distribution' (const|poisson)",
              )
            }
            match args[idx + 1] {
              "const" => rate_distribution = Const
              "poisson" => rate_distribution = Poisson
              other =>
                return Err(
                  "invalid rate distribution '\{other}' (expected const|poisson)",
                )
            }
            idx = idx + 2
          }
          "--assert" => {
            assert_enabled = Some(true)
            idx = idx + 1
          }
          "-L" | "--location" => {
            location = true
            idx = idx + 1
          }
          "-k" | "--insecure" => {
            insecure = true
            idx = idx + 1
          }
          "-c" | "--concurrency" => {
            if idx + 1 >= args.length() {
              return Err("missing value for '\{a}'")
            }
            let c : Int32 = @string.parse_int(args[idx + 1]) catch {
              _ => return Err("invalid concurrency '\{args[idx + 1]}'")
            }
            if c <= 0 {
              return Err("concurrency must be > 0")
            }
            concurrency = Some(c)
            idx = idx + 2
          }
          "-z" | "--duration" => {
            if idx + 1 >= args.length() {
              return Err("missing duration for '\{a}'")
            }
            match @dsl.parse_duration_ms(args[idx + 1]) {
              Some(ms) if ms > 0L => duration_ms = Some(ms)
              _ => return Err("invalid duration '\{args[idx + 1]}'")
            }
            idx = idx + 2
          }
          "-n" | "--requests" => {
            if idx + 1 >= args.length() {
              return Err("missing count for '\{a}'")
            }
            match parse_count_arg(args[idx + 1]) {
              Some(n) if n > 0L => requests = Some(n)
              _ => return Err("invalid requests count '\{args[idx + 1]}'")
            }
            idx = idx + 2
          }
          "--warmup" => {
            if idx + 1 >= args.length() {
              return Err("missing duration for '--warmup'")
            }
            match @dsl.parse_duration_ms(args[idx + 1]) {
              Some(ms) if ms >= 0L => warmup_ms = Some(ms)
              _ => return Err("invalid warmup duration '\{args[idx + 1]}'")
            }
            idx = idx + 2
          }
          "--threshold" => {
            if idx + 1 >= args.length() {
              return Err("missing expression for '--threshold'")
            }
            thresholds.push(args[idx + 1])
            idx = idx + 2
          }
          "-m" | "--method" => {
            if idx + 1 >= args.length() {
              return Err("missing HTTP method for '\{a}'")
            }
            http_method = args[idx + 1].to_upper()
            idx = idx + 2
          }
          "-H" | "--header" => {
            if idx + 1 >= args.length() {
              return Err("missing header for '\{a}' (expected 'Key: Value')")
            }
            match parse_kv_arg(args[idx + 1], ":") {
              Some((k, v)) => headers.push((k, v.trim().to_owned()))
              None =>
                return Err(
                  "invalid header '\{args[idx + 1]}' (expected 'Key: Value')",
                )
            }
            idx = idx + 2
          }
          "-d" | "--data" => {
            if idx + 1 >= args.length() {
              return Err("missing body for '\{a}'")
            }
            data = Some(args[idx + 1])
            idx = idx + 2
          }
          "--proxy" => {
            if idx + 1 >= args.length() {
              return Err("missing URL for '--proxy'")
            }
            proxy = Some(args[idx + 1])
            idx = idx + 2
          }
          "--report-json" => {
            if idx + 1 >= args.length() {
              return Err("missing path for '--report-json'")
            }
            report_json = Some(args[idx + 1])
            idx = idx + 2
          }
          _ =>
            if a.has_prefix("-") {
              return Err("unknown option '\{a}' for 'bench'")
            } else if target is None {
              target = Some(a)
              idx = idx + 1
            } else {
              return Err("unexpected extra argument '\{a}' for 'bench'")
            }
        }
      }
      match target {
        None => Err("'moontide bench' requires a URL or .tide/.hurl file")
        Some(t) =>
          Ok(
            Bench(
              target=t,
              concurrency~,
              duration_ms~,
              requests~,
              rate_per_sec~,
              rate_distribution~,
              warmup_ms~,
              assert_enabled~,
              thresholds~,
              http_method~,
              headers~,
              data~,
              location~,
              insecure~,
              proxy~,
              no_tui~,
              report_json~,
              global=g,
            ),
          )
      }
    }
    _ => Err("unknown command '\{sub}'. Run 'moontide --help' for usage.")
  }
}

///|
fn help_text() -> String {
  (
    #|moontide - Declarative API testing & high-concurrency load benchmarking tool
    #|
    #|USAGE:
    #|  moontide <COMMAND> [OPTIONS]
    #|
    #|COMMANDS:
    #|  check <FILES...>             Validate .tide/.hurl syntax and variable bindings (zero I/O)
    #|  test  <FILES...> [OPTIONS]   Run sequential API tests with captures and assertions
    #|  bench <URL|FILE> [OPTIONS]   Run single-URL or multi-step scenario load benchmark
    #|  fmt   <FILES...> [OPTIONS]   Format .tide/.hurl files canonically
    #|
    #|GLOBAL OPTIONS:
    #|  --var <KEY=VALUE>            Inject template variable (repeatable)
    #|  --env-file <PATH>            Load variables from .env file (--var overrides .env)
    #|  --file-root <DIR>            Sandbox root directory for file/csv/jsonschema references
    #|  --color <auto|always|never>  Control ANSI color output
    #|  -v, --verbose                Print request/response details
    #|  --very-verbose               Print headers (redacted) and timing breakdown
    #|  -V, --version                Show version
    #|  -h, --help                   Show this help
    #|
    #|TEST / BENCH HIGHLIGHTS:
    #|  -j, --jobs <N>               Parallel file execution for `test` (default 1)
    #|  --report-junit <PATH>        Export JUnit XML report for `test`
    #|  -c, --concurrency <N>        Closed-loop virtual users for `bench`
    #|  -q, --rate <QPS>             Open-loop target rate (e.g. 500 or 500/s)
    #|  --rate-distribution <MODE>   Open-loop interval distribution: const|poisson
    #|  --warmup <DUR>               Warmup period excluded from stats & thresholds
    #|  --no-tui                     Disable interactive live TUI (auto-disabled in CI/non-TTY)
    #|
    #|EXIT CODES:
    #|  0  All tests passed / all benchmark thresholds met
    #|  1  CLI argument error, missing file, or DSL syntax/check error
    #|  2  Runtime network error or assertion failure
    #|  3  Benchmark performance threshold breached
    #|
  )
}
