# 系统架构

> 状态：Phase 0 架构分层与包边界已冻结；详见 [设计决策 ADR](decisions/README.md)。

moontide 的核心架构原则是 **Target-Agnostic 纯核 + 可替换 `Transport` Trait + Master-Worker 多进程压测扩展**。

---

## 1. 分层架构图

```mermaid
graph TD
  CLI[cmd/moontide & cli] --> RUNNER[runner]
  CLI --> TUI[tui]
  CLI --> REPORTER[reporter]
  TUI --> RUNNER
  TUI --> STATS[stats]
  RUNNER --> TRANSPORT[transport]
  RUNNER --> ENGINE[engine]
  RUNNER --> STATS
  ENGINE --> DSL[dsl]
  REPORTER --> STATS
  REPORTER --> ENGINE
  WEB[JS/Wasm Playground] --> DSL
  WEB --> ENGINE
  WEB --> STATS
  WEB --> REPORTER
  WEB --> TRANSPORT
```

---

## 2. 包目录与多目标边界

```text
moontide/
├── moon.mod               # 模块元数据 (unmbt/moontide, preferred_target = "native")
├── moontide.mbt           # 根包公共门面（重导出核心契约）
├── dsl/                   # 词法、AST、.hurl/.tide 解析、静态校验、格式化 [Target-Agnostic]
├── engine/                # 模板求值、动态函数、Capture 与 Assert 引擎     [Target-Agnostic]
├── stats/                 # HDR Histogram、分步骤聚合、阈值判定、IPC 编码  [Target-Agnostic]
├── reporter/              # Console / JSON / JUnit XML / HTML 报告渲染     [Target-Agnostic]
├── transport/             # Transport Trait + HTTP 模型 (纯核) + Native/JS 适配
├── runner/                # test runner、闭环/开环 bench、Master-Worker、Mock [native/abstraction]
├── tui/                   # bench 实时仪表盘 & 交互调试器 (Milestone 2-3)   [native]
├── cli/                   # argparse 路由、退出码映射、.env 加载            [native]
├── cmd/moontide/          # 可执行二进制入口                                [native]
├── npm/                   # @unmbt/moontide：Native 优先启动器 + JS 后端包 [npm/Node/Bun]
├── .changeset/            # moonset 混合生态版本与发布配置                  [moonset]
└── examples/              # 示例 .tide / .hurl 脚本
```

### 强边界规则

1. **纯核四包（`dsl`、`engine`、`stats`、`reporter`）严禁声明 `supported_targets = "native"`**：
   - 必须保持纯同步、零宿主 I/O，在 CI 中同时通过 `native`、`wasm-gc` 与 `js` 编译和测试。
   - 任何需要系统时间、随机数、文件读取（如 `jsonschema`、CSV、二进制请求体）的功能均通过纯接口/预加载数据传入。
2. **双端异步协议隔离层（`transport` & `runner`）**：
   - `transport` 定义平台无关的异步 `Transport` Trait（`async fn send`）与 `HttpRequest`/`HttpResponse`/`TimingBreakdown` 模型；`runner` 的核心编排同样保持 `async` 跨目标。
   - Native 默认对接 `moonbitlang/core/async`（`http`/`tls`/`socket`/`websocket`），并在 M3–M4 按需接入 `moonhttp`/`moonquic`；Node.js / Bun 通过 JS FFI 对接 `node:http`/`node:https`（或 `undici`/`fetch`）；Web Playground 对接浏览器 Fetch API；单元测试使用内存 `FakeTransport`。
3. **Native 优先 + npm JS 回退分发（详见 [ADR-006](decisions/006-native-first-and-npm-js-distribution.md)）**：
   - `npm/` 发布的 `@unmbt/moontide` 入口（`npm/bin/moontide.mjs`）优先拉起对应平台的预编译 Native 二进制以获得 `<15ms` 冷启动与最高压测吞吐；在无原生二进制的平台、设置 `MOONTIDE_BACKEND=js` 或作为 JS/TS SDK 导入时，自动运行 MoonBit JS 后端编译产物。
   - MoonBit 模块（`moonbit:unmbt/moontide`）与 npm 包（`npm:@unmbt/moontide`）由 `moonset` 混合 workspace 统一管理版本、Changelog 与构建/发布顺序。
4. **宿主调度与表现层（`tui` / `cli` / `cmd/moontide`）**：
   - `runner` 的多进程 Master-Worker 协调与 Native 专用信号/文件适配限制在 Native 目标；Node.js / Bun 侧通过轻量 JS 宿主壳接入同一套 `runner` 与纯核。
   - 严禁在 `cli`、`tui` 或 `npm/` 包装层中复制 DSL 解析、断言求值或直方图统计逻辑。

---

## 3. Master-Worker 多进程压测架构（M3）

由于 MoonBit Native 后端当前引用计数（RC）非原子且不提供共享内存多线程，单进程协程事件循环受限于单核 CPU。为了突破单核吞吐上限（目标 8 核 >= 150,000 RPS），`moontide bench --workers <N>` 采用 **Master-Worker 多进程无共享架构**（详见 [ADR-004](decisions/004-master-worker-multiprocess-bench.md)）：

```text
                    +-------------------------------------+
                    |       Master Process                |
                    |  - Parse .tide & validate config    |
                    |  - Split concurrency / target QPS   |
                    |  - Merge WorkerDeltaFrames (200ms)  |
                    |  - Render live TUI & final report   |
                    |  - Enforce thresholds (Exit 0 / 3)  |
                    +------+-----------+-----------+------+
                           | IPC Pipe  | IPC Pipe  | IPC Pipe
               +-----------+     +-----+     +-----------+
               ▼                 ▼                       ▼
        +-------------+   +-------------+         +-------------+
        |  Worker #1  |   |  Worker #2  |   ...   |  Worker #N  |
        | core/async  |   | core/async  |         | core/async  |
        | Local HDR   |   | Local HDR   |         | Local HDR   |
        +-------------+   +-------------+         +-------------+
```

关键设计点：
- **零 Shell 拼接**：Master 通过参数数组自启动 `moontide __worker`（隐藏内部子命令）并附带只读配置管道，遵循 `SEC-003`。
- **增量无损合并**：每个 Worker 维护本地 `HdrHistogram` 与计数器，每 `200ms` 序列化为 `WorkerDeltaFrame` 发送给 Master 并清空增量桶；Master 执行无损 `merge`。
- **动态调速透传**：实时 TUI 中按下 `+`/`-` 时，Master 计算新目标速率/并发并广播控制帧给所有 Worker；按下 `q` / `Ctrl+C` 时优雅排水并等待最终汇总帧。

---

## 4. MoonBit 生态依赖策略

| 能力域 | 计划选型 | 引入阶段 | 隔离策略 |
|---|---|:---:|---|
| 基础标准库与 JSON | `moonbitlang/core` (`json`, `strconv`, `buffer`, `argparse`) | M1 | 零外部依赖 |
| 异步运行时与 HTTP/1.1 + TLS | `moonbitlang/core/async` (`http`, `tls`, `socket`, `fs`, `process`, `websocket`) | M1 | 全部封装在 `transport` / `runner` 内 |
| 正则、XML/HTML 与 JSON Schema | `moonbitlang/regexp`、`moonbitstack/moonxml`、`mizchi/jsonschema` | M2 | 封装在 `engine` 查询/校验适配模块中 |
| 实时 TUI 渲染 | `mizchi/tui`（或轻量跨平台原生 TTY 适配） | M2 | 限制在 `tui` 包内，纯核与 `runner` 零依赖 |
| HDR Histogram | 自研纯 MoonBit Target-Agnostic `stats` 包（原生支持无损 `merge` 与 IPC 编解码） | M1 | 零外部依赖，跨三端稳定 |
| HTTP/2 & HTTP/3 | `moonbitstack/moonhttp` + `moonbitstack/moonquic`（或等价 Sans-I/O 库） | M3–M4 | 置于 `transport` 显式 `--http2`/`--http3` 通道 |

> Phase 0 与纯核骨架阶段保持 **零第三方依赖**，仅依赖 `moonbitlang/core`，确保在任意环境下快速通过 `native`/`wasm-gc`/`js` 全目标检查。

---

## 5. 关键风险与缓解

1. **`core/async` API 演进风险**：通过 `transport::Transport` Trait 彻底解耦业务层与底层异步 HTTP 实现。
2. **高并发热路径 GC/RC 抖动**：在压测循环前预解析静态请求模板、预编译静态 Header 与目标地址，复用响应读取缓冲，配合 `--workers` 多进程分摊单进程分配压力。
3. **`.hurl` 语法长尾复杂度**：先交付高频 80% 核心子集并在 [DSL 规范](dsl-spec.md) 公开维护兼容矩阵，通过持续扩充 fixture 逐步收敛。
4. **H2/H3 服务端边缘兼容**：HTTP/1.1 作为默认稳定通道；H2/H3 初期作为显式开关，并以自动化集成测试（`httpbin`/`h2spec`）护航。
