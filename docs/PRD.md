# Moontide 产品需求文档（PRD）

* **项目名称**：Moontide（CLI 命令：`moontide`，可选短别名：`mt`）
* **一句话定位**：基于 MoonBit 打造的下一代 **API 声明式测试与高并发压测一体化工具**（*Write once, test & benchmark everywhere*）。
* **对标与超越**：融合 `hurl`（纯文本多步编排与断言）+ `oha`（实时 TUI 高并发压测），并在多步链路压测、交互式终端调试、现代协议支持及 Web/Wasm 跨端运行上形成差异化优势。

---

## 1. 背景与核心痛点

目前开发者的 API 质量保障链路存在明显的工具割裂：

| 场景 | 现有工具 | 核心痛点 |
| :--- | :--- | :--- |
| 单次调试 | `curl` / Postman | `curl` 难以做复杂链路断言；GUI 工具笨重、难以纳入 Git 版本控制 |
| 自动化回归 | `hurl` | 擅长多步功能测试，但无法直接用于性能压测，且重度绑定 `libcurl` |
| 单接口压测 | `oha` / `wrk` | 极快、有实时 TUI，但只支持静态单 URL，无法处理“登录→取 Token→下单”等带状态业务流 |
| 场景压测 | `k6` / Locust | 需要用 JS/Python 重写一遍测试脚本，与功能测试脚本完全割裂 |

**Moontide 的解法**：用同一份极简、可读、可 Git 管理的纯文本文件（`.tide` / 兼容 `.hurl`），实现**开发期交互调试 → CI 功能回归 → 压测期高并发基准测试**的全链路复用。

---

## 2. 核心设计原则

1. **零迁移成本**：核心 DSL 语法**高度兼容 `.hurl`**，现有 `hurl` 用户几乎零学习成本；通过清晰的扩展区块（如 `[Bench]`、`[Mock]`）支持压测与高级能力。
2. **开箱即用，渐进增强**：
   * 一行 URL 即可直接像 `oha` 一样起压测；
   * 写一个文本文件即可跑多步断言或场景压测。
3. **核心与运行时解耦（Multi-Target）**：解析器、断言引擎、统计模型与报告生成器保持 **Target-Agnostic**，同时支持编译为 **Native 二进制**（主力性能）、**Wasm (`moonx`)**（沙盒分发）与 **JS**（浏览器 Playground / 交互式文档）。
4. **统计严谨**：压测引擎必须采用高精度分位数统计（HDR Histogram）并区分闭环并发与开环恒定 QPS 模型（避免 Coordinated Omission 失真）。

---

## 3. 功能需求详细说明

### 3.1 DSL 语法规范（兼容 `.hurl` + `.tide` 扩展）

支持标准 HTTP 声明语法，单文件内可串联多个请求条目（Entry），通过变量传递状态：

```hurl
# 文件示例：checkout.tide

# Step 1: 登录并捕获 Token
POST {{base_url}}/api/v1/login
Content-Type: application/json
{
  "username": "{{user}}",
  "password": "{{pass}}"
}
HTTP 200
[Captures]
token: jsonpath "$.data.token"
session_id: cookie "JSESSIONID"
[Asserts]
jsonpath "$.code" == 0
duration < 300

# Step 2: 携带 Token 创建订单
POST {{base_url}}/api/v1/orders
Authorization: Bearer {{token}}
Content-Type: application/json
{
  "item_id": "{{random_int(1, 1000)}}",
  "qty": 1
}
HTTP 201
[Asserts]
jsonpath "$.order_id" matches "^ORD-[0-9]+$"
jsonschema "schemas/order.schema.json"   # Moontide 扩展：JSON Schema 校验

# Moontide 扩展：可选的压测配置区块（也可用 CLI 参数覆盖）
[Bench]
concurrency: 50
duration: 30s
rate: 500/s          # 开环恒定 QPS 模式
warmup: 3s
thresholds:
  p99 < 250ms
  error_rate < 0.1%
```

**核心 DSL 特性清单**：
* **模板与内置函数**：支持 `{{var}}` 变量替换、环境变量注入（`--variable` / `.env`），以及压测友好型动态函数（`{{uuid()}}`、`{{timestamp()}}`、`{{random_int(a,b)}}`、`{{csv("users.csv")}}` 数据驱动）。
* **捕获器（Captures）**：支持 `status`、`header`、`cookie`、`jsonpath`、`xpath`、`css`、`regex`、`body`、`bytes`、`sha256`。
* **断言器（Asserts）**：支持 `==`, `!=`, `>`, `>=`, `<`, `<=`, `startsWith`, `endsWith`, `contains`, `matches`, `exists`, `isString`, `isNumber`, `isCollection`, `count` 及扩展的 `jsonschema`。
* **请求体类型**：JSON、XML、GraphQL、Form URL-Encoded、Multipart 文件上传、纯文本、二进制文件引用。

---

### 3.2 模式一：功能测试与编排（`moontide test`）

对标并超越 `hurl`：
* **多文件与目录执行**：支持 glob 匹配批量执行测试集，支持文件间并行执行（`--jobs`）与失败即停（`--fail-fast`）。
* **重试与轮询**：支持 Entry 级 `[Options]` 配置 `retry`、`retry-interval`、`delay`、`timeout`、`location`（自动跟随重定向）、`insecure`（忽略 TLS 校验）。
* **会话隔离**：每个文件执行拥有独立的 Cookie Jar 与变量上下文；提供 `--very-verbose` 输出完整请求/响应头、TLS 握手与分阶段耗时（DNS / TCP / TLS / TTFB / Transfer）。
* **基线对比（Diff Mode）**：支持 `--record-baseline` 记录预期响应快照，后续执行 `--diff` 时高亮展示结构化 JSON/响应差异。

---

### 3.3 模式二：高并发压测引擎（`moontide bench`）

对标 `oha`，并补齐多步场景压测能力：

1. **双入口模式**：
   * **极速单接口模式**：`moontide bench https://api.example.com/v1/ping -c 100 -z 30s`（兼容 `oha` 常用参数习惯，如 `-n` 总请求数、`-z` 持续时间、`-c` 并发数、`-q` QPS 限速、`-m` 方法、`-H` 请求头、`-d` 请求体）。
   * **多步场景模式**：`moontide bench checkout.tide -c 50 -z 60s`。每个虚拟用户（VU）循环执行完整链路，自动维护各自的 Cookie Jar 和捕获变量。
2. **双负载模型**：
   * **闭环并发模式（Closed Model）**：固定 `N` 个并发协程全速运行。
   * **开环恒定速率模式（Open Model / `--rate`）**：按恒定 QPS 或泊松分布发包，防止服务端变慢时压测端“迁就性降速”（Coordinated Omission）。
3. **压测断言开关**：
   * 压测模式下默认校验 HTTP 状态码，可选开启 `--assert` 在高并发下持续校验业务断言，并将断言失败单独计入错误分类（区别于网络超时/连接重置）。
4. **精细化指标统计**：
   * 全局指标：总请求数、RPS、吞吐量（MB/s）、状态码分布、错误类型分布。
   * 延迟分位数：Min / Mean / P50 / P75 / P90 / P95 / P99 / P99.9 / Max（基于 HDR Histogram）。
   * **分步骤指标（场景压测专属）**：除整条链路总耗时外，独立展示 Step 1、Step 2... 各步骤的 RPS 与 P99，精准定位瓶颈接口。
   * 连接阶段拆解：DNS、TCP Connect、TLS Handshake、TTFB、Body Read 分布。

---

### 3.4 模式三：实时终端 TUI 与交互调试

1. **压测实时 TUI 面板（`bench` 默认开启，`--no-tui` 可关闭用于 CI）**：
   * 顶部进度条 / 剩余时间 / 实时 RPS 折线图（Sparkline）。
   * 中部实时延迟直方图（Response Time Histogram）与 P50/P90/P99 分位表。
   * 底部状态码分布与实时错误日志流。
   * **交互热键（超越 `oha`）**：
     * `+` / `-`：压测运行中**动态升降目标 QPS 或并发数**；
     * `Tab`：在“全局概览 / 分步骤拆解 / 慢请求采样详情”视图间切换；
     * `p`：暂停/继续采样视图；`q`：优雅停止并立即输出最终汇总。
2. **交互式 API 调试器（`moontide tui <file.tide>`）**：
   * 左侧展示请求步骤树，右侧分屏展示 Request / Response（语法高亮 + 折叠 JSON）与 Captures/Asserts 状态。
   * 支持单步执行、临时修改变量值并重放、一键将当前文件切换为 `bench` 模式试压。

---

### 3.5 协议与网络传输能力

* **Phase 1（MVP）**：HTTP/1.1、HTTPS (TLS)、Chunked 传输、gzip/deflate 解压、HTTP/HTTPS Proxy、连接池复用（Keep-Alive）。
* **Phase 2**：HTTP/2 多路复用（含压测流并发控制）、Cookie Jar、Multipart 上传。
* **Phase 3**：HTTP/3 (QUIC) 测试与压测、WebSocket 消息收发断言、SSE（Server-Sent Events）流式响应断言（适合测试 AI/LLM 流式接口）。

---

### 3.6 报告、门禁与 CI/CD 集成

* **退出码规范（Exit Codes）**：
  * `0`：全部测试通过 / 压测满足所有阈值；
  * `1`：命令行参数或 DSL 语法解析错误；
  * `2`：运行时网络错误或断言失败；
  * `3`：压测性能指标未达标（如 `p99 >= 250ms` 或 `error_rate >= 0.1%`，用于 CI 性能门禁）。
* **多格式导出**：
  * 终端彩色摘要；
  * **JSON**（机器可读，便于接入 Prometheus/Grafana 或二次分析）；
  * **JUnit XML**（直接对接 GitHub Actions / GitLab CI 测试报告视图）；
  * **单文件交互式 HTML 报告**（内嵌图表，可直接作为 CI Artifact 下载分享）。

---

### 3.7 特色差异化功能（Phase 3+）

* **内置 Mock Server（`moontide mock <file.tide> --port 8080`）**：复用 DSL 中定义的路径、状态码和响应结构快速拉起本地 Mock 服务，用于前端联调或自测压测引擎。
* **Web Playground（JS/Wasm 编译）**：将核心解析器与断言引擎编译为 JS/Wasm，提供零安装的在线 `.tide` 语法校验、预览与浏览器内直连调试页面。

---

## 4. CLI 命令体系设计

```text
moontide (mt) <COMMAND> [OPTIONS]

Commands:
  test   <FILES...>         执行 API 功能测试与断言（平替 hurl）
  bench  <URL | FILE>       执行单接口或多步场景高并发压测（平替并超越 oha）
  tui    <FILE>             打开交互式终端调试器
  check  <FILES...>         静态检查 .tide/.hurl 语法与变量引用（不发请求）
  fmt    <FILES...>         格式化 .tide/.hurl 文件
  mock   <FILE>             基于测试定义启动本地 Mock HTTP 服务

Global Options:
  -v, --verbose             输出详细请求/响应日志
  --var <KEY=VALUE>         注入模板变量（可多次指定）
  --env-file <PATH>         从 .env 文件加载变量
  --color <auto|always|never>
  -h, --help / -V, --version
```

---

## 5. 非功能性需求

1. **多核扩核架构（关键约束应对）**：
   * 由于目前 MoonBit Native 后端的引用计数（RC）非原子且无语言级共享内存多线程，单进程协程事件循环受限于单核 CPU。
   * **方案**：`moontide bench` 提供 `--workers <N>`（默认单核，高负载时自动或手动开启多核）。采用 **Master-Worker 多进程架构**：Master 负责解析脚本、分发压测配置与渲染 TUI；每个 Worker 独立运行一个 `core/async` 事件循环并维护本地 HDR Histogram，每 200ms 通过 IPC 管道将压缩后的增量直方图与计数器回传给 Master 进行无损合并。
2. **性能指标目标**：
   * CLI 冷启动耗时 < 15ms（Native 二进制）。
   * 压测引擎在单核本地回环（HTTP/1.1 Keep-Alive）下达到 >= 30,000 RPS；8 核多进程模式下达到 >= 150,000 RPS。
   * 压测期间内存占用平稳，长时压测（> 1 小时）无内存泄漏（依赖 HDR Histogram 的 O(1) 空间复杂度，而非存储原始延迟数组）。
3. **跨平台与分发**：
   * 支持 Linux (x86_64 / arm64)、macOS (Apple Silicon / Intel)、Windows (x86_64)。
   * 同时发布至 GitHub Releases（预编译二进制）、Homebrew、以及 `mooncakes.io`（支持 `moonx` 一键免安装运行）。

---

## 6. 技术架构与 MoonBit 生态选型

### 6.1 分层架构图

```text
+-----------------------------------------------------------------------+
|                       CLI / TUI / Web 表现层                           |
|   core/argparse   |   mizchi/tui (TUI)   |   JS/Wasm Playground API   |
+-----------------------------------------------------------------------+
                                    |
+-----------------------------------------------------------------------+
|                       应用调度层 (Orchestrator)                        |
|   Test Runner     |   Bench Master/Worker (process_pool + IPC)        |
|   Mock Server     |   Baseline Diff & Reporters (JSON/JUnit/HTML)     |
+-----------------------------------------------------------------------+
                                    |
+-----------------------------------------------------------------------+
|                 核心领域层 (Target-Agnostic Core)                      |
|   Lexer & Parser (.hurl/.tide)  |  Template & Variable Evaluator      |
|   Capture & Assertion Engine    |  HDR Histogram & Stats Aggregator   |
+-----------------------------------------------------------------------+
                                    |
+-----------------------------------------------------------------------+
|                   传输与协议抽象层 (Transport Trait)                    |
|  Native: core/async (http/tls/socket/ws) + moonhttp/moonquic (H2/H3)  |
|  JS/Web: Browser Fetch API                                            |
+-----------------------------------------------------------------------+
```

### 6.2 推荐依赖映射表

| 模块 | 推荐 MoonBit 标准库 / 社区包 | 说明 |
| :--- | :--- | :--- |
| CLI 参数解析 | `moonbitlang/core/argparse` | 标准库内置，零外部依赖 |
| 异步运行时 & 网络 | `moonbitlang/core/async` (`http`, `tls`, `socket`, `fs`, `process`, `websocket`) | 核心异步引擎（需启用 experimental 标志） |
| HTTP/2 & HTTP/3 & 高级协议 | `moonbitstack/moonhttp` + `moonbitstack/moonquic`（或 `Sam-Hui-dot/moon-http2`） | Sans-I/O 协议层，支撑 H2/H3、Cookie、Multipart、SSE |
| JSON & JSONPath | `moonbitlang/core/json` | 标准库内置解析与路径查询 |
| JSON Schema 校验 | `mizchi/jsonschema` | 契约断言扩展 |
| HTML/XML & XPath/CSS | `moonbitstack/moonxml` | 一站式支持 HTML5/XML 解析 + CSS Selector 4 + XPath 1.0 |
| 正则表达式 | `moonbitlang/regexp` | 响应正则匹配与提取 |
| 压缩与编解码 | `moonbitlang/core/compress` + `moonbitstack/moonbase` | gzip/deflate 与 Base64/Hex |
| 终端实时 TUI | `mizchi/tui` | Virtual DOM + 响应式信号 + 布局引擎 |
| 延迟直方图统计 | `clbbbb/moon-latency` / `guo-dong-123/moon-hlog`（或自研支持 IPC 合并的 HDR Histogram） | O(1) 内存高精度分位数计算 |
| 多核 Worker 进程池 | `mizchi/process_pool` 或 `core/async/process` | 突破单核事件循环压测上限 |

### 6.3 建议仓库包结构

```text
moontide/
├── moon.mod
├── cmd/moontide/          # CLI 入口 (argparse 路由)
├── dsl/                   # 词法分析、AST、解析器、格式化器 (Target-Agnostic)
├── engine/                # 变量求值、Capture、Assert (Target-Agnostic)
├── transport/             # Transport Trait + Native/JS 适配层 + 连接池
├── stats/                 # HDR Histogram、指标聚合、IPC 序列化 (Target-Agnostic)
├── runner/                # test runner & bench master/worker 调度器
├── tui/                   # bench 实时仪表盘 & 交互式调试器 (mizchi/tui)
├── reporter/              # Console / JSON / JUnit / HTML 报告生成器
└── examples/              # 示例 .tide 与 .hurl 脚本
```

---

## 7. 里程碑规划（Roadmap）

### Milestone 1：MVP — 跑通最小闭环（v0.1.0）
* **目标**：能替代基础 `hurl` + 基础 `oha`（单核、HTTP/1.1）。
* **交付物**：
  * `dsl`：支持基础 `.hurl` 请求语法、变量模板、HTTP 状态码/Header/JSONPath 断言与捕获。
  * `test`：支持单文件与多文件顺序执行、彩色终端输出与正确退出码。
  * `bench`：支持单 URL 和 `.tide` 文件的闭环并发压测、HDR Histogram 延迟统计与最终终端摘要（先不带复杂 TUI）。
  * `check`：静态语法校验。

### Milestone 2：实时 TUI 与完整断言生态（v0.2.0）
* **目标**：达到日常高频使用的爽感，体验接近并开始超越原版。
* **交付物**：
  * 基于 `mizchi/tui` 实现 `bench` 实时 TUI（RPS 折线图、延迟直方图、分步骤统计、运行中动态调 QPS 热键）。
  * 接入 `moonbitstack/moonxml`（XPath / CSS Selector）、`moonbitlang/regexp`、`mizchi/jsonschema`、Cookie Jar、Multipart 上传与 CSV 数据驱动。
  * 实现开环恒定速率压测（`--rate`）与性能阈值 CI 门禁（Exit Code `3`）。
  * 导出 JSON 与 JUnit XML 报告。

### Milestone 3：多核性能突破与现代协议（v0.3.0）
* **目标**：成为可用于生产级压测和现代架构测试的硬核工具。
* **交付物**：
  * Master-Worker 多进程压测架构（`--workers`），直方图无损聚合。
  * 接入 HTTP/2 多路复用压测与测试；接入 SSE（AI 流式接口断言）与 WebSocket 支持。
  * 实现 `moontide tui <file>` 交互式终端单步调试器。
  * 导出单文件交互式 HTML 压测与测试报告。

### Milestone 4：跨端生态与差异化壁垒（v1.0.0）
* **目标**：发挥 MoonBit 多后端独特优势。
* **交付物**：
  * HTTP/3 (QUIC) 支持。
  * `moontide mock` 内置 Mock Server 与基线 Diff 对比模式。
  * 编译核心层至 JS/Wasm，上线在线 **Moontide Playground** 与 `moonx` 沙盒包。

---

## 8. 关键技术风险与应对策略

| 风险项 | 影响 | 应对策略 |
| :--- | :--- | :--- |
| **`core/async` 尚处 experimental 阶段** | API 可能随 MoonBit 编译器升级有小幅变动 | 在 `transport/` 中通过 Trait 隔离底层网络调用，避免业务层直接耦合 `core/async` 细节 |
| **高并发下 GC / RC 抖动影响延迟准确性** | 压测端自身卡顿导致 P99 虚高 | 压测热路径尽量复用 buffer 与预解析请求模板，减少每请求的临时字符串分配；采用多进程分摊单进程负载 |
| **`.hurl` 语法细节庞大** | 初期全量兼容成本高，拖慢发布节奏 | 先实现 80% 最常用子集（HTTP 请求、JSON/Header/Regex 捕获与断言、变量），在文档中清晰维护兼容性矩阵，按需补齐 |
| **HTTP/2 & HTTP/3 社区库边缘兼容性** | 遇到特殊服务端实现时连接异常 | HTTP/1.1 作为默认稳定通道；H2/H3 初期作为显式开关（`--http2` / `--http3`），并引入 `httpbin` / `h2spec` 搭建自动化集成测试套件 |
