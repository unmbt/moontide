///|
/// Dynamic value stored in evaluation contexts and returned by capture queries.
#derive(Eq, Debug)
pub(all) enum Value {
  Null
  Bool(Bool)
  Int(Int64)
  Float(Double)
  Str(String)
  Bytes(Bytes)
  Json(Json)
}

///|
/// Evaluation error raised during template rendering, capture extraction, or query execution.
#derive(Eq, Debug)
pub(all) suberror EvalError {
  UnboundVariable(name~ : String)
  UnknownFunction(name~ : String)
  InvalidFunctionArgs(name~ : String, detail~ : String)
  InvalidJsonPath(path~ : String, detail~ : String)
  CaptureNotFound(name~ : String, detail~ : String)
  InvalidBodyEncoding(detail~ : String)
}

///|
/// Per-file or per-VU isolated variable and cookie context.
#derive(Eq, Debug)
pub(all) struct EvalContext {
  vars : Map[String, Value]
  cookies : Map[String, String]
  secret_keys : Array[String]
}

///|
/// Create an empty `EvalContext`.
pub fn EvalContext::new() -> EvalContext {
  { vars: {}, cookies: {}, secret_keys: [], }
}

///|
/// Injected deterministic hooks for dynamic template functions (`uuid()`, `timestamp()`, `random_int()`).
pub(all) struct DynamicHooks {
  now_ms : () -> Int64
  next_u64 : () -> UInt64
}

///|
/// Single assertion evaluation result.
#derive(Eq, Debug)
pub(all) struct AssertOutcome {
  passed : Bool
  query_display : String
  expected_display : String
  actual_display : String
  message : String?
  span : @dsl.SourceSpan
}

///|
/// Outcome of evaluating an `Entry`'s expected status, captures, and assertions.
#derive(Eq, Debug)
pub(all) struct EntryEvaluation {
  entry_index : Int32
  status_matched : Bool
  captures : Map[String, Value]
  asserts : Array[AssertOutcome]
  passed : Bool
}

///|
/// Render `{{var}}` and built-in dynamic function expressions in a template string.
declare pub fn render_template(
  template : String,
  ctx : EvalContext,
  hooks : DynamicHooks,
) -> String raise EvalError

///|
/// Render a parsed `RequestSpec` into a concrete `HttpRequest` using `ctx` and `hooks`.
declare pub fn build_http_request(
  spec : @dsl.RequestSpec,
  ctx : EvalContext,
  hooks : DynamicHooks,
) -> @transport.HttpRequest raise EvalError

///|
/// Evaluate response status matcher, extract `[Captures]`, and run `[Asserts]`.
declare pub fn evaluate_entry(
  entry : @dsl.Entry,
  response : @transport.HttpResponse,
  ctx : EvalContext,
  run_asserts? : Bool,
) -> EntryEvaluation raise EvalError
