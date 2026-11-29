# 编程 API

> 状态：Phase 0 形式化 Spec 契约已冻结于各包 `*_spec.mbt`；稳定版本与公开签名以 `moon info` 生成的 `pkg.generated.mbti` 为准。

moontide 不仅是一个独立 CLI，其核心能力同样面向 MoonBit 库开发者、自动化测试集成与浏览器端 Playground 开放复用。

---

## 1. 公共包一览

| 包路径 | 职责 | 支持目标 | 稳定阶段 |
|---|---|---|---|
| `unmbt/moontide` | 根包门面（重导出版本与常用核心类型/入口） | `native` + `wasm-gc` + `js` | M1 |
| `unmbt/moontide/dsl` | `.hurl`/`.tide` 解析、静态检查与格式化 | `native` + `wasm-gc` + `js` | M1 |
| `unmbt/moontide/engine` | 模板变量求值、Capture 提取与 Assert 评估 | `native` + `wasm-gc` + `js` | M1 |
| `unmbt/moontide/stats` | HDR Histogram、分步骤统计、阈值门禁与 IPC 帧编解码 | `native` + `wasm-gc` + `js` | M1 |
| `unmbt/moontide/reporter` | 终端摘要、JSON、JUnit XML 与 HTML 报告纯渲染 | `native` + `wasm-gc` + `js` | M1–M3 |
| `unmbt/moontide/transport` | `Transport` Trait、HTTP 请求/响应/耗时模型与错误分类 | Trait 跨目标；Native/JS 实现分目标 | M1 |
| `unmbt/moontide/runner` | 功能测试编排与压测执行器（注入 `Transport` / `Clock` / `Rng`） | 核心调度跨目标；多进程 IPC 为 `native` | M1–M3 |

---

## 2. 核心入口预览（Spec 契约）

```text
@dsl:
  parse_document(source : String, file? : String) -> TideDocument raise ParseError
  check_document(doc : TideDocument, provided_vars~ : Array[String]) -> Array[Diagnostic]
  format_document(doc : TideDocument) -> String

@engine:
  render_template(template : String, ctx : EvalContext, hooks : DynamicHooks) -> String raise EvalError
  evaluate_entry(entry : Entry, response : HttpResponse, ctx : EvalContext) -> EntryEvaluation raise EvalError

@stats:
  HdrHistogram::new(max_value_us? : Int64, sigfigs? : Int) -> HdrHistogram raise StatsError
  HdrHistogram::record(self : HdrHistogram, value_us : Int64) -> Unit raise StatsError
  HdrHistogram::merge(self : HdrHistogram, other : HdrHistogram) -> Unit raise StatsError
  HdrHistogram::percentile(self : HdrHistogram, quantile : Double) -> Int64
  HdrHistogram::summary(self : HdrHistogram) -> LatencySummary
  evaluate_thresholds(summary : BenchSummary, rules : Array[ThresholdRule]) -> Array[ThresholdEvaluation]
  encode_delta_frame(frame : WorkerDeltaFrame) -> Bytes
  decode_delta_frame(bytes : Bytes) -> WorkerDeltaFrame raise StatsError

@reporter:
  render_test_console(report : TestReport, color? : Bool) -> String
  render_test_json(report : TestReport) -> Json
  render_bench_console(report : BenchReport, color? : Bool) -> String
  render_bench_json(report : BenchReport) -> Json
  render_junit_xml(report : TestReport) -> String

@transport:
  pub(open) trait Transport {
    async fn send(Self, HttpRequest) -> HttpResponse raise TransportError
  }

@runner:
  async fn run_test_document(doc : TideDocument, transport : &Transport, options : TestRunOptions) -> FileTestReport noraise
  async fn run_bench_document(doc : TideDocument, transport : &Transport, options : BenchRunOptions) -> BenchReport noraise
```

---

## 3. 可注入宿主能力（无副作用测试核心）

为保证 `engine` 与 `runner` 既能在高并发 Native 运行时执行，也能在 `wasm-gc`/`js` 与确定性单元测试中零网络运行，外部副作用统一通过以下能力接口注入：

- **`Transport`（`@moontide/transport`）**：封装 HTTP/HTTPS（及后续 H2/H3/WS/SSE）请求发送与分阶段耗时采集。单元测试只需提供内存 `FakeTransport` 即可覆盖重试、重定向、超时、连接重置与多步 Token 捕获全链路。
- **`DynamicHooks`（`@moontide/engine`）**：封装 `now_ms()`（`Clock`）、`next_u64()`（`Rng`，驱动 `uuid()` / `random_int()`）与 `read_csv_cell(file, row, col)`。测试时传入固定种子即可获得 100% 确定性快照。

---

## 4. 版本与兼容性策略

1. 公共 API 契约以各包 `*_spec.mbt` 与 `pkg.generated.mbti` 为唯一事实源。
2. 在 `0.x` 演进期间，优先通过新增字段默认值构造器、新增公开函数保持兼容；进入 `1.0.0` 后严格遵守 SemVer，破坏性变更必须升主版本并记录 ADR。
3. JSON 报告信封的 `schemaVersion` 独立于包版本演进，向后兼容只增不删字段。

---

## 5. API 安全边界

- 纯核包不接触环境变量、文件系统或网络，可安全运行于浏览器与 Wasm 沙箱。
- `reporter` 默认在渲染层对 `Authorization`、`Proxy-Authorization`、`Cookie`、`Set-Cookie` 及 `secret_keys` 进行脱敏，除非调用方显式启用 `redact=false`。
- `runner` 在读取脚本引用的外部文件前必须通过路径规范化校验，拒绝跳出 `file_root` 沙箱。
