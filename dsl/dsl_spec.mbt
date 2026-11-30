///|
/// Source span for diagnostics, errors, and formatted references.
#derive(Eq, Debug)
pub(all) struct SourceSpan {
  file : String
  line : Int32
  column : Int32
  offset : Int32
  length : Int32
}

///|
/// Parse error raised when lexing or parsing `.tide` / `.hurl` documents.
#derive(Eq, Debug)
pub(all) suberror ParseError {
  UnexpectedToken(message~ : String, span~ : SourceSpan)
  UnexpectedEof(expected~ : String, span~ : SourceSpan)
  InvalidSection(name~ : String, span~ : SourceSpan)
  InvalidThreshold(detail~ : String, span~ : SourceSpan)
}

///|
/// Diagnostic severity returned by static checks (`moontide check`).
#derive(Eq, Debug)
pub(all) enum DiagnosticSeverity {
  Error
  Warning
}

///|
/// Static diagnostic emitted by `check_document` without network I/O.
#derive(Eq, Debug)
pub(all) struct Diagnostic {
  severity : DiagnosticSeverity
  code : String
  message : String
  span : SourceSpan
}

///|
/// Supported HTTP methods (standard RFC methods plus custom uppercase verbs).
#derive(Eq, Debug)
pub(all) enum HttpMethod {
  Get
  Head
  Post
  Put
  Delete
  Connect
  Options
  Trace
  Patch
  Custom(String)
}

///|
/// Key-value pair preserving source location.
#derive(Eq, Debug)
pub(all) struct KeyValue {
  key : String
  value : String
  span : SourceSpan
}

///|
/// Request body representation.
#derive(Eq, Debug)
pub(all) enum RequestBody {
  Empty
  Text(String)
  Json(String)
  Form(Array[KeyValue])
  FileRef(String)
  Multipart(Array[KeyValue])
  Base64(String)
  Hex(String)
}

///|
/// Entry-level `[Options]` configuration.
#derive(Eq, Debug)
pub(all) struct EntryOptions {
  name : String?
  timeout_ms : Int64?
  delay_ms : Int64?
  retry : Int32?
  retry_interval_ms : Int64?
  location : Bool?
  insecure : Bool?
}

///|
/// Construct default empty `EntryOptions`.
pub fn EntryOptions::default() -> EntryOptions {
  {
    name: None,
    timeout_ms: None,
    delay_ms: None,
    retry: None,
    retry_interval_ms: None,
    location: None,
    insecure: None,
  }
}

///|
/// HTTP request specification inside an `Entry`.
#derive(Eq, Debug)
pub(all) struct RequestSpec {
  http_method : HttpMethod
  url : String
  headers : Array[KeyValue]
  query_params : Array[KeyValue]
  body : RequestBody
  options : EntryOptions
  span : SourceSpan
}

///|
/// Expected HTTP version matcher on the response line.
#derive(Eq, Debug)
pub(all) enum HttpVersionMatcher {
  Any
  Http10
  Http11
  Http2
  Http3
}

///|
/// Expected HTTP status matcher on the response line.
#derive(Eq, Debug)
pub(all) enum StatusMatcher {
  Any
  Exact(Int32)
  Class(Int32) // e.g., 2 for 2xx, 4 for 4xx
}

///|
/// Query expression used in `[Captures]` and `[Asserts]`.
#derive(Eq, Debug)
pub(all) enum QueryExpr {
  Status
  Duration
  Header(String)
  Cookie(String)
  JsonPath(String)
  XPath(String)
  Css(String)
  Regex(String)
  Body
  Bytes
  Sha256
}

///|
/// Assertion literal value.
#derive(Eq, Debug)
pub(all) enum AssertValue {
  Null
  Bool(Bool)
  Int(Int64)
  Float(Double)
  Str(String)
}

///|
/// Assertion predicate applied to a `QueryExpr`.
#derive(Eq, Debug)
pub(all) enum Predicate {
  Equal(AssertValue)
  NotEqual(AssertValue)
  GreaterThan(AssertValue)
  GreaterOrEqual(AssertValue)
  LessThan(AssertValue)
  LessOrEqual(AssertValue)
  StartsWith(String)
  EndsWith(String)
  Contains(String)
  Matches(String)
  Exists
  IsEmpty
  IsString
  IsNumber
  IsBoolean
  IsCollection
  IsObject
  CountEqual(Int32)
  JsonSchema(String)
}

///|
/// Variable capture rule inside `[Captures]`.
#derive(Eq, Debug)
pub(all) struct CaptureSpec {
  name : String
  query : QueryExpr
  span : SourceSpan
}

///|
/// Assertion rule inside `[Asserts]`.
#derive(Eq, Debug)
pub(all) struct AssertSpec {
  query : QueryExpr
  negated : Bool
  predicate : Predicate
  span : SourceSpan
}

///|
/// Optional expected response block attached to an `Entry`.
#derive(Eq, Debug)
pub(all) struct ResponseSpec {
  version : HttpVersionMatcher
  status : StatusMatcher
  captures : Array[CaptureSpec]
  asserts : Array[AssertSpec]
  span : SourceSpan
}

///|
/// Single request/response step inside a `.tide` or `.hurl` document.
#derive(Eq, Debug)
pub(all) struct Entry {
  index : Int32
  request : RequestSpec
  response : ResponseSpec?
  span : SourceSpan
}

///|
/// Comparison operator for `[Bench] thresholds`.
#derive(Eq, Debug)
pub(all) enum ThresholdOp {
  Lt
  Lte
  Gt
  Gte
}

///|
/// Performance gate rule declared in `[Bench] thresholds` or `--threshold`.
#derive(Eq, Debug)
pub(all) struct ThresholdRule {
  metric : String
  op : ThresholdOp
  value : Double
  unit : String
  span : SourceSpan
}

///|
/// Optional `[Bench]` section controlling load-testing defaults.
#derive(Eq, Debug)
pub(all) struct BenchConfig {
  concurrency : Int32?
  duration_ms : Int64?
  requests : Int64?
  rate_per_sec : Double?
  warmup_ms : Int64?
  workers : Int32?
  assert_enabled : Bool?
  thresholds : Array[ThresholdRule]
}

///|
/// Parsed `.tide` / `.hurl` document AST.
#derive(Eq, Debug)
pub(all) struct TideDocument {
  file : String
  entries : Array[Entry]
  bench : BenchConfig?
}

///|
/// Parse a `.tide` or `.hurl` source string into a `TideDocument` AST.
declare pub fn parse_document(
  source : String,
  file? : String,
) -> TideDocument raise ParseError

///|
/// Run static syntax, duplicate-section, and variable-binding checks without I/O.
declare pub fn check_document(
  doc : TideDocument,
  provided_vars~ : Array[String],
) -> Array[Diagnostic]

///|
/// Format a `TideDocument` into canonical `.tide` text (idempotent).
declare pub fn format_document(doc : TideDocument) -> String
