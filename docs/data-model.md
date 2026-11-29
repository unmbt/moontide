# 数据模型

> 状态：Phase 0 冻结 M1 核心领域模型；精确 MoonBit 类型定义以各包 `*_spec.mbt` 及 `moon info` 生成的 `pkg.generated.mbti` 为准。

---

## 1. 核心数据流全景

```text
Source (.tide / .hurl)
  │  @dsl.parse_document
  ▼
TideDocument
  ├─ Entry[]
  │    ├─ RequestSpec   (method, url_template, headers, query, body, options)
  │    └─ ResponseSpec? (version, status_matcher, captures, asserts)
  └─ BenchConfig?       (concurrency, duration, requests, rate, warmup, thresholds)
  │
  │  @engine.render_request + @transport.Transport::send
  ▼
HttpResponse + TimingBreakdown (dns, tcp, tls, ttfb, transfer, total)
  │
  │  @engine.evaluate_entry
  ▼
EntryResult (captures, assert_results, status, timing, error?)
  ├─▶ TestReport / JUnit / HTML (@reporter)
  └─▶ HdrHistogram + StepStats + ThresholdEvaluation (@stats)
        └─▶ WorkerIpcDelta (Master-Worker 无损合并)
```

---

## 2. DSL AST 模型（`@moontide/dsl`）

- **`SourceSpan`**：`file: String`, `line: Int`, `column: Int`, `offset: Int`, `length: Int`（所有语法错误、静态诊断、断言失败均绑定源码位置）。
- **`TideDocument`**：
  - `entries : Array[Entry]`（至少 1 个条目，除非仅解析独立 `[Bench]` 片段）
  - `bench : BenchConfig?`（可选顶层压测配置）
- **`Entry`**：
  - `index : Int`（0-based 序号）
  - `name : String?`（来自 `[Options] name` 或注释标记）
  - `request : RequestSpec`
  - `response : ResponseSpec?`
  - `span : SourceSpan`
- **`RequestSpec`**：`method : HttpMethod`, `url : String`, `headers : Array[HeaderEntry]`, `query_params : Array[KeyValue]`, `form_params : Array[KeyValue]`, `body : RequestBody`, `options : EntryOptions`。
- **`ResponseSpec`**：`version : HttpVersionMatcher`, `status : StatusMatcher`, `captures : Array[CaptureSpec]`, `asserts : Array[AssertSpec]`。
- **`CaptureSpec`**：`name : String`, `query : QueryExpr`, `span : SourceSpan`。
- **`AssertSpec`**：`query : QueryExpr`, `negated : Bool`, `predicate : Predicate`, `span : SourceSpan`。
- **`BenchConfig`**：`concurrency : Int?`, `duration_ms : Int64?`, `requests : Int64?`, `rate_per_sec : Double?`, `warmup_ms : Int64?`, `workers : Int?`, `assert_enabled : Bool?`, `thresholds : Array[ThresholdRule]`。

### AST 不变量

1. 解析器必须确定性输出 AST：相同输入文本在 `native` / `wasm-gc` / `js` 产生完全一致的 AST 与诊断位置。
2. 格式化器满足幂等性：`format_document(parse_document(format_document(doc))) == format_document(doc)`。
3. 任何语法错误必须携带精确的 `SourceSpan`，不得 panic。

---

## 3. 求值与断言模型（`@moontide/engine`）

- **`Value`**：统一动态值模型，覆盖 `Null | Bool(Bool) | Int(Int64) | Float(Double) | Str(String) | Bytes(Bytes) | Json(Json)`。
- **`EvalContext`**：
  - `vars : Map[String, Value]`（单文件或单 VU 私有变量上下文，支持优先级：Entry 局部 > Captures > `--var` > `.env`）
  - `cookies : Map[String, String]`（隔离 Cookie Jar）
  - `secret_keys : Array[String]`（标记需要脱敏输出的键名）
- **`AssertOutcome`**：`passed : Bool`, `query_display : String`, `expected_display : String`, `actual_display : String`, `message : String?`, `span : SourceSpan`。
- **`EntryEvaluation`**：`entry_index : Int`, `status_matched : Bool`, `captures : Map[String, Value]`, `asserts : Array[AssertOutcome]`, `passed : Bool`。

### 求值不变量

1. 模板求值与动态函数（`uuid()`、`timestamp()`、`random_int(a,b)`）通过显式 `Clock` / `Rng` 能力注入，纯函数测试完全可复现。
2. 同一脚本并发执行多个 VU 时，每个 VU 必须拥有独立的 `EvalContext`，严禁跨 VU 共享可变状态。

---

## 4. 传输与耗时拆解模型（`@moontide/transport`）

- **`HttpRequest`**：`method : String`, `url : String`, `headers : Array[(String, String)]`, `body : Bytes`, `timeout_ms : Int64`, `follow_redirects : Bool`, `insecure_tls : Bool`, `protocol : HttpProtocol`。
- **`TimingBreakdown`**（单位：微秒 `Int64`）：
  - `dns_us : Int64`
  - `tcp_connect_us : Int64`
  - `tls_handshake_us : Int64`
  - `ttfb_us : Int64`
  - `body_transfer_us : Int64`
  - `total_us : Int64`
- **`HttpResponse`**：`protocol : HttpProtocol`, `status : Int`, `headers : Array[(String, String)]`, `body : Bytes`, `timing : TimingBreakdown`。
- **`TransportError`**：清晰区分 `DnsFailed`、`ConnectFailed`、`TlsFailed`、`Timeout`、`ProtocolError`、`Cancelled`、`InvalidRequest`，便于压测错误分类统计。

---

## 5. 统计、HDR 直方图与 IPC 模型（`@moontide/stats`）

- **`HdrHistogram`**（不透明类型，O(1) 内存）：
  - 默认记录范围：`1 us` ～ `60,000,000 us`（60 秒），有效数字精度 `sigfigs = 3`（相对误差 <= 0.1%）。
  - 核心操作：`new(max_value_us~, sigfigs~)`、`record(value_us)`、`merge(other)`、`percentile(q)`（`0.0..=100.0`）、`min()`、`max()`、`mean()`、`count()`。
- **`LatencySummary`**：`count : Int64`, `min_us`, `mean_us`, `p50_us`, `p75_us`, `p90_us`, `p95_us`, `p99_us`, `p999_us`, `max_us`。
- **`ErrorCategory`**：`NetworkTimeout | ConnectionReset | DnsError | TlsError | StatusMismatch | AssertionFailed | ProtocolError | Other`。
- **`StepMetrics`**：每个 Entry 独立维护 `step_index`, `step_name`, `requests`, `errors`, `rps`, `latency : LatencySummary`。
- **`BenchSummary`**：`elapsed_ms`, `total_requests`, `total_bytes_received`, `rps`, `throughput_bytes_per_sec`, `status_codes : Map[Int, Int64]`, `error_counts : Map[String, Int64]`, `latency : LatencySummary`, `timing_phases : PhaseSummary?`, `steps : Array[StepMetrics]`。
- **`ThresholdEvaluation`**：`rule : String`, `passed : Bool`, `actual_display : String`, `expected_display : String`。
- **`WorkerDeltaFrame`**（M3 IPC）：`worker_id : Int`, `seq : Int64`, `delta_requests : Int64`, `delta_bytes : Int64`, `status_deltas : Map[Int, Int64]`, `error_deltas : Map[String, Int64]`, `histogram_payload : Bytes`（压缩增量直方图桶，可由 Master 无损 `merge`）。

### 统计不变量

1. **合并结合律与无损性**：将样本拆分到多个 `HdrHistogram` 分别 `record` 后执行 `merge`，得到的 `count`、`min`、`max` 与各分位数与单实例全量 `record` 完全等价。
2. **内存上界固定**：写入 `10^8` 个样本后，`HdrHistogram` 占用的数组长度与写入 `1` 个样本时完全一致。
3. **预热隔离**：`warmup` 阶段内的请求绝不进入最终统计直方图或阈值评估。
