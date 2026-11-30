# 需求规格

> 状态：Milestone 1（`v0.1.0` MVP）与 Milestone 2（`v0.2.0` 实时 TUI、开环负载模型、并行测试与完整断言生态）核心需求均已落地为 `Implemented`；纯核 4 包（`dsl`/`engine`/`stats`/`reporter`）在 `native`/`wasm-gc`/`js` 全目标通过严格门禁；Milestone 3–4 需求处于 `Proposed` 规划状态。

### 开发验证约束

本地提交前必须执行与 CI 等效的严格检查：

```bash
moon check --target native --deny-warn
moon check --target wasm-gc --deny-warn
moon check --target js --deny-warn
moon info && moon fmt --check
```

普通不带 `--deny-warn` 的检查不能作为通过依据。涉及已实现模块时同步运行 `moon test --target native`（纯核加跑 `moon test --target wasm-gc`）。

---

## 1. 问题与目标

开发者在日常 API 开发与交付中面临四重割裂：调试用 `curl`/Postman，功能回归用 `hurl`，单接口压测用 `oha`/`wrk`，有状态场景压测被迫再用 `k6`/Locust 重写脚本。

**moontide 的核心目标**：

- 提供高度兼容 `.hurl` 的声明式纯文本 DSL（`.tide` / `.hurl`），让单份脚本同时承担调试、CI 回归与高并发场景压测。
- 提供 `oha` 级别的开箱即用单 URL 极速压测体验，并自然延伸至多步有状态虚拟用户（VU）链路压测与分步骤 P99 统计。
- 用 O(1) 内存 HDR Histogram、开环/闭环双负载模型与 Master-Worker 多进程架构保障压测统计准确性与多核吞吐。
- 将解析器、断言引擎、统计聚合与报告生成器沉淀为 Target-Agnostic 纯核，支持 Native / Wasm (`moonx`) / JS（Web Playground）多后端复用。

## 2. 非目标

- 不打造重型 GUI 桌面客户端或云端 SaaS 测试平台。
- 不追求在 v0.1.0 一次性实现 `hurl` 与 `curl` 的全部冷门历史选项，而是先覆盖 80% 高频核心子集并公开维护兼容矩阵。
- 不在纯核包中引入宿主机网络/文件/终端 I/O。
- 不依赖 `libcurl` C 动态库作为核心 HTTP 引擎（保持纯 MoonBit 生态可控性与跨端能力）。

## 3. 用户与使用场景

| 角色 | 场景 | 主要入口 |
|---|---|---|
| 后端/API 开发者 | 编写声明式脚本调试多步接口并在本地快速验证 | `moontide test`、`moontide tui` |
| QA / CI 维护者 | 批量运行回归用例、输出 JUnit/JSON 报告与性能门禁 | `moontide check`、`moontide test`、`moontide bench --no-tui` |
| 性能工程师 | 单接口快速打压或还原“登录→下单”有状态链路定位瓶颈步骤 | `moontide bench <URL \| FILE>` |
| 前端/联调开发者 | 复用接口契约拉起本地 Mock 服务或在浏览器 Playground 校验脚本 | `moontide mock`、JS/Wasm Playground |
| MoonBit 集成作者 | 复用 `.tide` 解析、断言求值、HDR 直方图或自定义 `Transport` | `@moontide/dsl`、`@moontide/engine`、`@moontide/stats` |

---

## 4. 功能需求（FR）

| ID | 需求 | 验收条件 | 目标里程碑 | 状态 | 规格/测试映射 |
|---|---|---|---|---|---|
| FR-001 | `.hurl`/`.tide` 基础词法与语法解析 | 解析多 Entry HTTP 请求（方法、URL、Header、JSON/Text/Form/GraphQL/File Body）、预期版本/状态码、`[Captures]`、`[Asserts]`、`[Options]`、`[Bench]`；语法错误精准定位行号与列号。 | M1 | `Implemented` | `dsl/lexer.mbt`、`dsl/parser.mbt`、`dsl/dsl_*_test.mbt` |
| FR-002 | 模板变量与内置动态函数 | 支持 `{{var}}` 替换、`--var` 与 `.env` 注入，以及 `{{uuid()}}`、`{{timestamp()}}`、`{{random_int(a,b)}}`；未定义变量在静态检查或运行前明确报错。 | M1 | `Implemented` | `engine/template.mbt`、`cli/env_file.mbt`、`engine/engine_*_test.mbt` |
| FR-003 | 核心 Capture 与 Assert 引擎 | M1 支持 `status`/`header`/`cookie`/`jsonpath`/`body`/`bytes`/`sha256` 捕获，及 `==`/`!=`/`>`/`>=`/`<`/`<=`/`startsWith`/`endsWith`/`contains`/`exists`/`isString`/`isNumber`/`isCollection`/`count` 与 `duration` 断言。 | M1 | `Implemented` | `engine/evaluate.mbt`、`engine/jsonpath.mbt`、`engine/sha256.mbt`、`engine/engine_*_test.mbt` |
| FR-004 | 静态检查（`check`）与格式化（`fmt`） | `check` 零网络 I/O 校验语法、重复区块与未绑定变量并输出行列诊断；`fmt` 输出规范化 `.tide` 源码且幂等。 | M1–M2 | `Implemented` | `dsl/check.mbt`、`dsl/format.mbt`、`dsl/dsl_*_test.mbt`、`cli/run.mbt` |
| FR-005 | 功能测试编排（`test`） | 单文件顺序执行多 Entry 并隔离 Cookie Jar/变量上下文；支持多文件/glob、`--jobs` 并行、`--fail-fast`、Entry `[Options]`（`retry`/`retry-interval`/`delay`/`timeout`/`location`/`insecure`）与 `--very-verbose` 耗时拆解。 | M1–M2 | `Implemented` | `runner/test_runner.mbt`、`runner/runner_m2_test.mbt`、`cli/cli_integration_test.mbt` |
| FR-006 | 单 URL 与多步场景压测（`bench`） | 支持直接传 URL（兼容 `oha` 参数 `-c`/`-z`/`-n`/`-q`/`-m`/`-H`/`-d`）或传 `.tide` 脚本；多步模式下每个 VU 独立维护 Cookie 与变量循环执行链路。 | M1 | `Implemented` | `runner/bench_runner.mbt`、`cli/cli_integration_test.mbt` |
| FR-007 | HDR Histogram 统计与分步骤指标 | 计算全局总请求、RPS、吞吐量、状态码与错误分类、Min/Mean/P50/P75/P90/P95/P99/P99.9/Max，以及场景压测各 Step 独立 RPS/P99 与连接阶段耗时分布。 | M1 | `Implemented` | `stats/histogram.mbt`、`stats/stats_*_test.mbt` |
| FR-008 | 闭环并发与开环恒定速率模型 | M1 实现闭环并发（固定 `N` 协程）；M2 实现开环恒定 QPS / 泊松发包（`--rate` / `--rate-distribution`）与 `warmup` 预热剔除，防止 Coordinated Omission。 | M1 (闭环) / M2 (开环) | `Implemented` | `runner/bench_runner.mbt`、`runner/runner_m2_test.mbt`、`docs/decisions/003-hdr-histogram-and-open-closed-load.md` |
| FR-009 | 压测断言开关与性能门禁 | 压测默认校验 HTTP 状态码，传 `--assert` 时持续执行业务断言并单独归类错误；解析 `[Bench] thresholds` 或 CLI `--threshold`，不达标时以退出码 `3` 失败。 | M1–M2 | `Implemented` | `stats/thresholds.mbt`、`runner/bench_runner.mbt`、`cli/cli_integration_test.mbt` |
| FR-010 | 终端报告与多格式导出 | M1 输出终端摘要与 JSON；M2 补齐 JUnit XML；M3 输出单文件交互式 HTML 报告（内嵌直方图/分位图表）。 | M1–M3 | `Implemented` (Console/JSON/JUnit) | `reporter/console.mbt`、`reporter/json.mbt`、`reporter/junit.mbt`、`reporter/reporter_*_test.mbt` |
| FR-011 | 完整断言生态与数据驱动 | 支持 XPath / CSS Selector、正则 `matches`/`regex`（含捕获组）、`jsonschema`、Cookie Jar 完整语义、Multipart 文件上传与 `{{csv("file.csv")}}` 数据驱动。 | M2 | `Implemented` | `dsl/dsl_m2_test.mbt`、`engine/regex.mbt`、`engine/xml_html.mbt`、`engine/jsonschema.mbt`、`engine/csv.mbt`、`engine/cookies.mbt`、`engine/engine_m2_test.mbt` |
| FR-012 | `bench` 实时终端 TUI | 默认开启（`--no-tui` 可关闭，非 TTY / CI 自动降级），基于 `unmbt/tui` 展示进度条、实时 RPS Sparkline、延迟直方图、分位表、状态码分布与错误流；支持 `+`/`-` 动态调速、`Tab` 切视图、`p` 暂停、`q` 优雅退出。 | M2 | `Implemented` | `tui/state.mbt`、`tui/dashboard.mbt`、`tui/session.mbt`、`tui/tui_test.mbt` |
| FR-013 | Master-Worker 多核扩核压测 | `--workers <N>` 启动独立 Worker 进程运行 `core/async` 循环，每 200ms 通过 IPC 管道回传压缩增量 HDR Histogram 由 Master 无损合并。 | M3 | `Proposed` | `stats/stats_spec.mbt`、`docs/decisions/004-master-worker-multiprocess-bench.md` |
| FR-014 | HTTP/1.1 + HTTPS 传输层 | 支持 HTTP/1.1、HTTPS (TLS)、Chunked、gzip/deflate 解压、HTTP/HTTPS Proxy 与 Keep-Alive 连接池复用，通过 `Transport` Trait 隔离底层运行时。 | M1 | `Implemented` | `transport/response.mbt`、`transport/native/client.mbt`、`cli/cli_integration_test.mbt` |
| FR-015 | 现代协议扩展（HTTP/2、SSE、WS、HTTP/3） | M3 支持 HTTP/2 多路复用（`--http2`）、SSE 流式事件断言（适配 AI/LLM）与 WebSocket 收发断言；M4 支持 HTTP/3 (QUIC / `--http3`)。 | M3–M4 | `Proposed` | `docs/architecture.md` |
| FR-016 | 交互式 API 调试器（`tui`） | 左侧请求步骤树，右侧分屏展示 Request/Response（语法高亮+折叠 JSON）与 Captures/Asserts；支持单步执行、临时改变量重放与一键切换 `bench` 试压。 | M3 | `Proposed` | `docs/commands.md` |
| FR-017 | 内置 Mock Server（`mock`） | `moontide mock <file.tide> --port 8080` 根据 DSL 路径、状态码、响应头与响应体自动启动本地 Mock HTTP 服务，支持 `[Mock]` 延迟/模板扩展。 | M4 | `Proposed` | `docs/dsl-spec.md`、`docs/commands.md` |
| FR-018 | 基线快照对比（Diff Mode） | `test --record-baseline` 记录响应快照，`test --diff` 高亮结构化 JSON/Header/Status 差异。 | M4 | `Proposed` | `docs/commands.md` |
| FR-019 | Web Playground（JS/Wasm） | 将纯核 `dsl`/`engine`/`stats`/`reporter` 编译为 JS/Wasm，结合 Browser Fetch Adapter 提供在线语法检查、预览与直连调试。 | M4 | `Proposed` | `docs/architecture.md` |
| FR-020 | Node.js / Bun JS 后端与 npm 双模分发 | 通过 `@unmbt/moontide` 发布至 npm：CLI 启动器优先拉起 Native 二进制，缺省平台或 `MOONTIDE_BACKEND=js` 时无缝回退至 MoonBit JS 后端运行 `check`/`test`/`bench`/`mock`，并同步导出 JS/TS SDK。 | M1–M3 | `Implemented` (M1 JS 后端与启动器) | `js_sdk/js_sdk.mbt`、`npm/scripts/build.mjs`、`npm/bin/moontide.mjs` |

---

## 5. 非功能需求（NFR）

| ID | 需求 | 验收条件 | 状态 | 验证证据 |
|---|---|---|---|---|
| NFR-001 | 冷启动延迟 | Native Release 二进制 CLI 冷启动（`moontide --version` / `check` 简单文件）< `15 ms`。 | `Accepted` | 待 M1 实测基准 |
| NFR-002 | 压测吞吐目标 | 本地回环 HTTP/1.1 Keep-Alive：单核 >= `30,000 RPS`；8 核 `--workers 8` >= `150,000 RPS`。 | `Accepted` | 待 M1/M3 回环压测基准 |
| NFR-003 | 长时压测 O(1) 内存 | HDR Histogram 占用常数内存（固定桶数），持续压测 >= 1 小时 RSS 无持续增长、无泄漏。 | `Accepted` | `stats/stats_difficult_test.mbt` + M3 长稳演练 |
| NFR-004 | 多目标纯核兼容 | `dsl`、`engine`、`stats`、`reporter` 同步纯函数零宿主 I/O，同时通过 `native`、`wasm-gc`、`js` 检查与测试。 | `Accepted` | `moon check --target native/wasm-gc/js --deny-warn` |
| NFR-005 | 跨平台支持 | 支持 Linux (`x86_64`/`arm64`)、macOS (`arm64`/`x86_64`)、Windows (`x86_64`) 构建与运行；不依赖 POSIX shell 特性。 | `Accepted` | CI 跨平台矩阵 |
| NFR-006 | 统计精度与无损聚合 | HDR Histogram 支持 3 位有效数字精度（相对误差 <= 0.1%），多 Worker 直方图合并结果与单实例全量记录一致。 | `Accepted` | `stats/stats_mid_test.mbt` |

---

## 6. 安全需求（SEC）

| ID | 需求 | 验收条件 | 状态 | 验证证据 |
|---|---|---|---|---|
| SEC-001 | 凭据与敏感头脱敏 | 默认输出、JSON/JUnit/HTML 报告与错误日志自动脱敏 `Authorization`、`Proxy-Authorization`、`Cookie`、`Set-Cookie` 及敏感变量值。 | `Accepted` | `reporter/reporter_mid_test.mbt` |
| SEC-002 | 文件读取沙箱 | `file,path;`、CSV 数据源、`jsonschema` 路径默认限制在工作目录或 `--file-root` 之内，拒绝 `..` 路径穿越。 | `Accepted` | `dsl` / `runner` 安全测试 |
| SEC-003 | 无 Shell 注入 | Worker 进程启动与任何外部调用均采用可执行路径 + 参数数组，绝不拼接 shell 命令字符串。 | `Accepted` | `runner` IPC 审查与测试 |
| SEC-004 | TLS 默认安全 | 默认严格校验服务器证书；仅在显式 `--insecure` 或 `[Options] insecure: true` 时放行并在报告显著标识。 | `Accepted` | `transport` TLS 测试 |
| SEC-005 | 跨 Host 重定向凭据隔离 | 启用 `location: true` 自动重定向且目标 Host 变更时，默认剥离 `Authorization` 与 `Cookie` 头。 | `Accepted` | `runner` 重定向测试 |

---

## 7. 编程 API 与运维需求（API / OPS）

| ID | 需求 | 验收条件 | 状态 | 验证证据 |
|---|---|---|---|---|
| API-001 | 形式化 Spec 契约先行 | 每个核心包提供只读 `*_spec.mbt` 与分级黑盒测试，`pkg.generated.mbti` 纳入版本控制审查。 | `Accepted` | 各包 `*_spec.mbt` + `moon info` |
| API-002 | 可注入 `Transport` / `Clock` / `Rng` | `runner` 与 `engine` 不硬编码真实网络、时间或随机源，可完全使用内存 Fake 测试。 | `Accepted` | `transport/transport_spec.mbt`、`engine/engine_spec.mbt` |
| OPS-001 | 多渠道分发 | GitHub Releases 预编译二进制（附 `SHA256SUMS`）、npm（`@unmbt/moontide`，Native 优先 + JS 后端回退）、Homebrew formula 及 `mooncakes.io`（支持 `moonx` 免安装运行）。 | `Accepted` | `npm/package.json`、`docs/decisions/006-native-first-and-npm-js-distribution.md` |
| OPS-002 | CI 性能门禁无缝接入 | 提供稳定退出码 `0/1/2/3`、`--no-tui` 自动检测非 TTY 环境、JUnit XML 与 JSON 报告输出。 | `Accepted` | `docs/commands.md`、`docs/decisions/005-exit-codes-and-ci-gating.md` |
| OPS-003 | `moonset` 混合生态发版治理 | 使用 `moonset` 统一管理 `moonbit:unmbt/moontide` 与 `npm:@unmbt/moontide`（含后续多平台 Native 可选包）的 changeset、固定版本组、`build` bridge、Changelog 与发布计划。 | `Implemented` (配置与发现已验收) | `.changeset/config.json`、`moonset status --verbose` |

---

## 8. 退出码契约

| 退出码 | 含义 | 典型场景 |
|:---:|---|---|
| `0` | 全部成功 | 所有功能测试通过，或压测完成且满足全部 `thresholds` 阈值 |
| `1` | 参数或静态错误 | CLI 参数无效、文件不存在、`.tide`/`.hurl` 词法/语法解析错误、`check` 发现未定义变量 |
| `2` | 运行时错误或断言失败 | DNS/TCP/TLS/超时等网络错误、HTTP 状态码不符或 `[Asserts]` 断言失败 |
| `3` | 性能阈值门禁未达标 | 压测完成但违反 `[Bench] thresholds` 或 `--threshold`（如 `p99 >= 250ms`、`error_rate >= 0.1%`） |

---

## 9. 关键验收场景（M1 MVP）

1. 执行 `moontide check examples/checkout.tide`：不发起任何网络请求，合法脚本退出 `0`；存在语法错误或未声明引用时打印 `file:line:col` 诊断并退出 `1`。
2. 执行 `moontide test examples/checkout.tide --var base_url=...`：Step 1 捕获 `token` 与 `session_id`，Step 2 成功插值携带 `Authorization: Bearer ...` 并完成全部 `jsonpath` / `duration` 断言，退出 `0`。
3. 任意一步断言失败时输出清晰期望值/实际值对比并退出 `2`；`--fail-fast` 启用时跳过后续文件。
4. 执行 `moontide bench http://127.0.0.1:<port>/ping -c 32 -z 5s --no-tui`：输出总请求数、RPS、状态码分布与 HDR Histogram 分位数（P50/P90/P95/P99/Max），退出 `0`。
5. 执行 `moontide bench examples/checkout.tide -c 16 -z 10s --no-tui`：除全局指标外输出 Step 1 / Step 2 各自 RPS 与 P99；若 `p99` 超过阈值则输出违例项并退出 `3`。
6. `dsl`、`engine`、`stats`、`reporter` 四个纯核包在 `native`、`wasm-gc`、`js` 三个目标下均通过 `moon check --deny-warn` 与单元测试。
