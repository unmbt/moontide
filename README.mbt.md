<div align="center">

# 🌊 moontide

**月引潮汐，一次编排，测试与压测同行。**
*Write once, test & benchmark everywhere.*

基于 [MoonBit](https://www.moonbitlang.com) 打造的下一代 **API 声明式测试与高并发压测一体化工具**
A next-generation declarative API testing & high-concurrency load benchmarking tool built in MoonBit

<br/>

![Status](https://img.shields.io/badge/status-Phase%200%20SDD%20Spec-8A7FBA?style=flat-square)
![MoonBit](https://img.shields.io/badge/MoonBit-Native%20%7C%20Wasm%20%7C%20JS-3B82F6?style=flat-square)
![License](https://img.shields.io/badge/license-MIT-2EA44F?style=flat-square)
![Inspired by](https://img.shields.io/badge/inspired%20by-hurl%20%2B%20oha-F59E0B?style=flat-square)

[中文](#-中文) · [English](#-english) · [文档 Docs](docs/README.md) · [PRD](docs/PRD.md) · [路线图 Roadmap](docs/roadmap.md)

</div>

---

<a id="-中文"></a>

## 🇨🇳 中文

### 缘起

开发者的 API 质量保障链路长期被割裂在四套工具之间：`curl` / Postman 做手工调试，`hurl` 跑多步功能回归，`oha` / `wrk` 做单接口高并发压测，`k6` / Locust 再用 JS/Python 重写一套有状态场景脚本。

**moontide**（CLI 命令：`moontide`，短别名：`mt`）把 `hurl` 的纯文本多步编排与断言能力，与 `oha` 的实时 TUI 高并发压测引擎融为一体：用同一份极简、可读、可 Git 管理的 `.tide`（高度兼容 `.hurl`）脚本，贯通**开发期交互调试 → CI 功能回归 → 压测期多步高并发基准测试与性能门禁**。

> [!NOTE]
> **当前状态：Phase 0（SDD 规格与形式化契约阶段）。**
> 完整 PRD、需求追踪表、DSL 规范、CLI 命令契约、数据模型、架构设计、ADR 及各核心包 `*_spec.mbt` 契约与黑盒测试骨架已就绪，即将进入 Milestone 1（v0.1.0 MVP）实现。详见 [需求规格](docs/requirements.md) 与 [路线图](docs/roadmap.md)。

### 核心特性

- **零迁移成本的声明式 DSL**：高度兼容 `.hurl` 语法（请求、Header、Body、状态码、`[Captures]`、`[Asserts]`、`[Options]`），并以清晰的 `[Bench]`、`[Mock]`、`jsonschema` 与压测动态函数（`{{uuid()}}`、`{{random_int(a,b)}}`、`{{csv("users.csv")}}`）渐进增强。
- **单接口极速压测 + 多步场景压测**：一行 URL 即可像 `oha` 一样起压测；传入 `.tide` 文件即可让每个虚拟用户（VU）完整运行“登录 → 捕获 Token → 下单”链路，并输出全局与**分步骤** P99 指标。
- **统计严谨，杜绝失真**：采用 O(1) 内存高精度 **HDR Histogram** 计算 P50/P75/P90/P95/P99/P99.9，同时支持**闭环并发**（`-c`）与**开环恒定速率**（`--rate`）负载模型，避免 Coordinated Omission。
- **多核扩核架构**：采用 Master-Worker 多进程模型（`--workers`），各 Worker 独立运行 `core/async` 事件循环并周期回传压缩增量直方图，由 Master 无损合并并渲染实时 TUI。
- **实时 TUI 与交互式调试**：压测中支持热键动态调速（`+`/`-`）、切换全局/分步骤/慢请求视图（`Tab`）；`moontide tui <file>` 提供分屏请求调试与一键试压。
- **Native 优先 + npm JS 双模分发**：主力提供原生二进制（`<15ms` 冷启动、`150k+ RPS`），同时通过 `@unmbt/moontide` 发布至 npm——`npx` / `bunx` 优先调用平台原生二进制，无原生二进制或作为 JS/TS SDK 导入时无缝回退至 MoonBit JS 后端在 Node.js / Bun 上运行；全仓库采用 [moonset](https://github.com/unmbt/moonset) 统一管理 MoonBit + npm 混合版本与发布。

### 一瞥（`.tide` / `.hurl` 脚本）

```hurl
# examples/checkout.tide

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
jsonschema "schemas/order.schema.json"

# 可选压测配置区块（可用 CLI 参数覆盖）
[Bench]
concurrency: 50
duration: 30s
rate: 500/s
warmup: 3s
thresholds:
  p99 < 250ms
  error_rate < 0.1%
```

### 安装与运行方式（设计契约）

```bash
# MoonBit 原生安装（主力满血性能）
moon install unmbt/moontide/cmd/moontide

# Node.js / Bun 零安装运行（Native 优先，自动回退 MoonBit JS 后端）
npx @unmbt/moontide check examples/checkout.tide
bunx @unmbt/moontide bench https://api.example.com/v1/ping -c 50 -z 10s
```

### 快速上手（设计契约）

```bash
# 1. 静态检查语法与变量引用（不发网络请求）
moontide check examples/checkout.tide

# 2. 执行多步 API 功能测试与断言（平替 hurl）
moontide test examples/checkout.tide --var base_url=https://api.example.com --var user=alice --var pass=secret

# 3. 极速单接口高并发压测（兼容 oha 习惯）
moontide bench https://api.example.com/v1/ping -c 100 -z 30s

# 4. 多步场景压测 + 开环恒定 QPS + 多核扩核 + CI 性能门禁
moontide bench examples/checkout.tide -c 50 --rate 500/s -z 60s --workers 4 --no-tui --report-json bench.json

# 5. 打开交互式终端调试器 / 基于契约拉起本地 Mock 服务（Milestone 3-4）
moontide tui examples/checkout.tide
moontide mock examples/checkout.tide --port 8080
```

### 理念

| | 原则 | 释义 |
|:-:|---|---|
| 📜 | **一份脚本，全链路复用** | 纯文本 `.tide` / `.hurl` 纳入 Git 版本控制，开发调试、CI 回归、场景压测共享同一份事实源。 |
| 🧮 | **纯核跨端，副作用隔离** | 解析器、断言引擎、HDR 直方图与报告渲染零宿主 I/O，同时支持 Native / Wasm / JS。 |
| 📊 | **统计严谨，拒绝失真** | HDR Histogram 常数内存高精度分位数 + 闭环/开环双负载模型，真实反映服务端尾延迟。 |
| ⚡ | **多进程扩核，无损聚合** | Master-Worker 绕开单核事件循环上限，通过增量直方图 IPC 实现可线性扩展的压测吞吐。 |
| 🚦 | **退出码与报告即契约** | `0/1/2/3` 清晰划分成功、语法错误、功能失败与性能门禁，原生输出 JSON / JUnit XML / HTML。 |

### 工作流与命令一览

```mermaid
flowchart LR
  A["🔍 check / fmt<br/>静态检查与格式化"] --> B["🧪 test<br/>多步功能测试"]
  B --> C["📈 bench<br/>单接口/场景压测"]
  C --> D["🚦 thresholds<br/>CI 性能门禁"]
  B -.-> E["🖥️ tui / mock<br/>交互调试与本地 Mock"]
```

| 命令 | 作用 | 网络请求 | 目标里程碑 |
|---|---|:---:|:---:|
| `check` | 静态检查 `.tide`/`.hurl` 语法与变量引用 | — | M1 (v0.1.0) |
| `test` | 执行多步 API 功能测试与断言（平替 `hurl`） | ✅ | M1 (v0.1.0) |
| `bench` | 执行单接口或多步场景高并发压测（平替并超越 `oha`） | ✅ | M1–M3 |
| `fmt` | 规范化格式化 `.tide`/`.hurl` 文件 | — | M1–M2 |
| `tui` | 打开交互式分屏终端调试器 | ✅ | M3 (v0.3.0) |
| `mock` | 基于 `.tide` 契约启动本地 Mock HTTP 服务 | 本地监听 | M4 (v1.0.0) |

完整参数、报告格式与退出码契约见 [命令契约](docs/commands.md)。

### 架构

```text
moontide/
├─ cmd/moontide/         CLI 二进制入口与退出码映射 (native)
├─ dsl/                  词法分析、AST、.hurl/.tide 解析与格式化 (Target-Agnostic)
├─ engine/               模板求值、动态函数、Capture 与 Assert 引擎 (Target-Agnostic)
├─ stats/                HDR Histogram、分步骤指标、阈值门禁与 IPC 编码 (Target-Agnostic)
├─ reporter/             Console / JSON / JUnit XML / HTML 报告渲染 (Target-Agnostic)
├─ transport/            Transport Trait、HTTP 请求/响应模型与 Native/JS 适配
├─ runner/               test runner、bench 闭环/开环调度与 Master-Worker 协调
├─ tui/                  bench 实时仪表盘与交互调试器 (Milestone 2-3)
├─ npm/                  @unmbt/moontide（Native 优先启动器 + JS 后端包）
├─ .changeset/           moonset 统一混合生态版本与发布配置
└─ examples/             示例 .tide / .hurl 脚本
```

详见 [系统架构](docs/architecture.md) 与 [设计决策 ADR](docs/decisions/README.md)。

### 路线图

| 阶段 | 版本 | 主题 | 状态 |
|:---:|:---:|---|:---:|
| Phase 0 | — | SDD 规格契约、ADR 与 `*_spec.mbt` 接口骨架 | 已完成 |
| Milestone 1 | `v0.1.0` | MVP：基础 `.hurl` 解析、`test`、`bench`（闭环+HDR）、`check` | 进行中 |
| Milestone 2 | `v0.2.0` | 实时 TUI（热键调速）、XPath/CSS/Regex/Schema、开环 `--rate`、JSON/JUnit | 已规划 |
| Milestone 3 | `v0.3.0` | Master-Worker 多核压测、HTTP/2、SSE/WebSocket、`tui` 调试器、HTML 报告 | 已规划 |
| Milestone 4 | `v1.0.0` | HTTP/3 (QUIC)、`mock` 服务、基线 Diff、JS/Wasm Web Playground & `moonx` | 已规划 |

每个阶段的退出条件见 [Roadmap](docs/roadmap.md)。

### 文档索引

[产品需求 PRD](docs/PRD.md) · [SDD 规约](docs/sdd.md) · [需求规格](docs/requirements.md) · [DSL 规范](docs/dsl-spec.md) · [命令契约](docs/commands.md) · [数据模型](docs/data-model.md) · [系统架构](docs/architecture.md) · [编程 API](docs/api.md) · [测试策略](docs/test-strategy.md) · [路线图](docs/roadmap.md) · [常见问题 FAQ](docs/faq.md) · [设计决策](docs/decisions/README.md)

### 参与开发（SDD）

```bash
moon check --target native --deny-warn   # 严格类型检查
moon check --target wasm-gc --deny-warn  # 验证纯核跨目标兼容
moon info && moon fmt --check            # 校验公共接口与格式
```

欢迎通过 Issue 与 Pull Request 参与共建。提交前请务必阅读 [AGENTS.md](AGENTS.md) 与 [docs/sdd.md](docs/sdd.md)：**先有契约，后有代码**。

### 许可

以 [MIT](LICENSE) 授权。

<div align="right"><a href="#-moontide">↑ 回到顶部</a></div>

---

<a id="-english"></a>

## 🇬🇧 English

### Genesis

Modern API quality workflows are fragmented across four separate toolchains: `curl` / Postman for ad-hoc debugging, `hurl` for multi-step functional regression, `oha` / `wrk` for single-endpoint load testing, and `k6` / Locust when stateful scenario benchmarks force you to rewrite tests in JS or Python.

**moontide** (CLI: `moontide`, optional short alias: `mt`) unifies the plain-text declarative multi-step orchestration of `hurl` with the real-time TUI high-concurrency load engine of `oha`. Author a single readable, Git-friendly `.tide` (highly `.hurl`-compatible) script and reuse it across **interactive debugging → CI functional regression → high-concurrency scenario benchmarking & performance gates**.

> [!NOTE]
> **Current status: Phase 0 (SDD Specifications & Formal Contracts).**
> The PRD, traceable requirements, DSL specification, CLI contract, data model, architecture, ADRs, and formal `*_spec.mbt` package contracts with type-checked black-box test skeletons are in place. Milestone 1 (`v0.1.0` MVP) implementation is next. See [Requirements](docs/requirements.md) and [Roadmap](docs/roadmap.md).

### Key Capabilities

- **Zero-migration declarative DSL**: High compatibility with `.hurl` syntax (requests, headers, bodies, status checks, `[Captures]`, `[Asserts]`, `[Options]`), progressively enhanced with `[Bench]`, `[Mock]`, `jsonschema`, and load-friendly dynamic functions (`{{uuid()}}`, `{{random_int(a,b)}}`, `{{csv("users.csv")}}`).
- **One-liner single URL & stateful multi-step benchmarks**: Benchmark any URL directly with `oha`-style flags (`-c`, `-z`, `-n`, `-q`), or pass a `.tide` script so each virtual user (VU) loops through full stateful flows ("login → capture token → create order") with both global and **per-step** P99 latencies.
- **Statistically rigorous at O(1) memory**: Uses an **HDR Histogram** for accurate P50/P75/P90/P95/P99/P99.9 percentiles without storing raw latency arrays, supporting both **closed-loop concurrency** (`-c`) and **open-loop constant-rate** (`--rate`) models to prevent Coordinated Omission.
- **Multi-core Master-Worker scaling**: Scales past single-core event-loop limits via `--workers <N>`, where each worker runs an independent `core/async` loop and streams compressed delta histograms over IPC for lossless aggregation.
- **Real-time TUI & interactive debugger**: Live sparklines, latency histograms, status distributions, and hotkeys (`+`/`-` to adjust target QPS/concurrency on the fly, `Tab` to switch views), plus `moontide tui <file>` for split-pane step debugging.
- **Native-first + npm JS dual-mode distribution**: Ships precompiled native binaries (`<15ms` cold start, `150k+ RPS`) as the primary engine, alongside `@unmbt/moontide` on npm—`npx` / `bunx` automatically prefers a native platform binary when installed and falls back seamlessly to the MoonBit-compiled JS backend on Node.js / Bun (and exports a JS/TS SDK). Both MoonBit and npm releases are unified with [moonset](https://github.com/unmbt/moonset).

### A Glimpse (`.tide` / `.hurl`)

```hurl
# examples/checkout.tide

# Step 1: Authenticate and capture token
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

# Step 2: Create order using captured token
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
jsonschema "schemas/order.schema.json"

# Optional Moontide benchmark block (overridable via CLI flags)
[Bench]
concurrency: 50
duration: 30s
rate: 500/s
warmup: 3s
thresholds:
  p99 < 250ms
  error_rate < 0.1%
```

### Installation & Usage (Design Contract)

```bash
# MoonBit native binary (maximum throughput & <15ms cold start)
moon install unmbt/moontide/cmd/moontide

# Node.js / Bun zero-install CLI (Native-first with MoonBit JS backend fallback)
npx @unmbt/moontide check examples/checkout.tide
bunx @unmbt/moontide bench https://api.example.com/v1/ping -c 50 -z 10s
```

### Quick Start (Design Contract)

```bash
# 1. Static syntax & variable reference check (zero network I/O)
moontide check examples/checkout.tide

# 2. Run multi-step API functional tests & assertions (hurl replacement)
moontide test examples/checkout.tide --var base_url=https://api.example.com --var user=alice --var pass=secret

# 3. Single-endpoint high-concurrency benchmark (oha-compatible ergonomics)
moontide bench https://api.example.com/v1/ping -c 100 -z 30s

# 4. Stateful scenario benchmark with open-loop QPS, multi-worker scaling & CI gate
moontide bench examples/checkout.tide -c 50 --rate 500/s -z 60s --workers 4 --no-tui --report-json bench.json

# 5. Interactive TUI debugger / contract-driven local mock server (Milestones 3-4)
moontide tui examples/checkout.tide
moontide mock examples/checkout.tide --port 8080
```

### Philosophy

| | Principle | In essence |
|:-:|---|---|
| 📜 | **One script, full lifecycle** | Plain-text `.tide` / `.hurl` lives in Git and powers interactive debugging, CI regression, and load testing alike. |
| 🧮 | **Target-agnostic pure core** | Lexer, parser, assertion engine, HDR histogram, and report renderers perform zero host I/O and compile to Native, Wasm, and JS. |
| 📊 | **Honest statistics** | O(1)-memory HDR Histograms and explicit closed vs. open load models eliminate Coordinated Omission bias. |
| ⚡ | **Multi-process scale** | Master-Worker IPC merges worker histograms losslessly, overcoming single-core event-loop ceilings. |
| 🚦 | **Contractual exit codes & reports** | `0/1/2/3` cleanly distinguish pass, syntax error, assertion/network failure, and performance gate failure. |

### Workflow & Commands

```mermaid
flowchart LR
  A["🔍 check / fmt<br/>static lint & format"] --> B["🧪 test<br/>multi-step assertions"]
  B --> C["📈 bench<br/>URL & scenario load"]
  C --> D["🚦 thresholds<br/>CI performance gate"]
  B -.-> E["🖥️ tui / mock<br/>debug & local mock"]
```

| Command | Purpose | Network I/O | Milestone |
|---|---|:---:|:---:|
| `check` | Static syntax & variable-reference validation | — | M1 (v0.1.0) |
| `test` | Execute multi-step functional API tests (`hurl` replacement) | ✅ | M1 (v0.1.0) |
| `bench` | Single-URL or multi-step load benchmarking (`oha`+ replacement) | ✅ | M1–M3 |
| `fmt` | Format `.tide` / `.hurl` files canonically | — | M1–M2 |
| `tui` | Launch interactive split-pane terminal debugger | ✅ | M3 (v0.3.0) |
| `mock` | Start a local mock HTTP server derived from `.tide` specs | Local listen | M4 (v1.0.0) |

Full flags, output schemas, and exit codes are specified in the [Command Contract](docs/commands.md).

### Architecture

```text
moontide/
├─ cmd/moontide/         CLI binary entry & exit-code mapping (native)
├─ dsl/                  Lexer, AST, .hurl/.tide parser & formatter (Target-Agnostic)
├─ engine/               Template evaluator, dynamic funcs, Capture & Assert engine (Target-Agnostic)
├─ stats/                HDR Histogram, per-step metrics, thresholds & IPC codec (Target-Agnostic)
├─ reporter/             Console / JSON / JUnit XML / HTML pure renderers (Target-Agnostic)
├─ transport/            Transport trait, HTTP models & Native/JS adapters
├─ runner/               Test runner, closed/open bench scheduler & Master-Worker IPC
├─ tui/                  Live bench dashboard & interactive debugger (Milestones 2-3)
├─ npm/                  @unmbt/moontide (Native-first launcher + JS backend package)
├─ .changeset/           moonset unified mixed-workspace release config
└─ examples/             Sample .tide / .hurl scripts
```

See [Architecture](docs/architecture.md) and [Architecture Decision Records](docs/decisions/README.md).

### Roadmap

| Phase | Release | Focus | Status |
|:---:|:---:|---|:---:|
| Phase 0 | — | SDD specifications, ADRs & formal `*_spec.mbt` contracts | Completed |
| Milestone 1 | `v0.1.0` | MVP: core `.hurl` DSL, `test`, closed-loop `bench` + HDR, `check` | Next |
| Milestone 2 | `v0.2.0` | Live TUI (dynamic QPS hotkeys), XPath/CSS/Regex/Schema, `--rate`, JSON/JUnit | Planned |
| Milestone 3 | `v0.3.0` | Master-Worker multi-core bench, HTTP/2, SSE/WebSocket, `tui`, HTML reports | Planned |
| Milestone 4 | `v1.0.0` | HTTP/3 (QUIC), `mock` server, baseline Diff, JS/Wasm Playground & `moonx` | Planned |

Exit criteria for each phase are detailed in the [Roadmap](docs/roadmap.md).

### Documentation

[PRD](docs/PRD.md) · [SDD Rules](docs/sdd.md) · [Requirements](docs/requirements.md) · [DSL Spec](docs/dsl-spec.md) · [Commands](docs/commands.md) · [Data Model](docs/data-model.md) · [Architecture](docs/architecture.md) · [API](docs/api.md) · [Test Strategy](docs/test-strategy.md) · [Roadmap](docs/roadmap.md) · [FAQ](docs/faq.md) · [Decisions](docs/decisions/README.md)

### Contributing (SDD)

```bash
moon check --target native --deny-warn   # strict type check
moon check --target wasm-gc --deny-warn  # verify multi-target pure core
moon info && moon fmt --check            # verify public API & formatting
```

Issues and pull requests are warmly welcome. Please read [AGENTS.md](AGENTS.md) and [docs/sdd.md](docs/sdd.md) before contributing: **contract first, code after**.

### License

Released under the [MIT](LICENSE) License.

<div align="center">

<br/>

*月升潮起，一纸契约，兼顾功能与性能。*
*Write once, test & benchmark everywhere.*

<a href="#-moontide">↑ Back to top</a>

</div>
