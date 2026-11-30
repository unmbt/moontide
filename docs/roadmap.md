# Roadmap

> Roadmap 只描述可交付能力与退出条件，不承诺日历日期。前一阶段未满足退出条件前，不盲目扩张下一阶段范围。

---

## Phase 0 — SDD 规格契约与包骨架（已完成）

**交付内容**：
- 完整 SDD 文档体系：`PRD.md`、`sdd.md`、`requirements.md`、`dsl-spec.md`、`commands.md`、`data-model.md`、`architecture.md`、`api.md`、`test-strategy.md`、`faq.md` 与 `ADR-001`～`ADR-006`。
- 中英文双语 `README.mbt.md`（同步链接 `README.md`）与协作指南 `AGENTS.md`。
- 核心包 formal spec 骨架（`dsl`、`engine`、`stats`、`reporter`、`transport`、`runner`、`cmd/moontide`）与分级黑盒测试骨架，以及示例脚本 `examples/`。
- `moonset` 混合生态配置（`.changeset/config.json`）与 `@unmbt/moontide` npm 启动器骨架（`npm/`，Native 优先 + JS 后端回退）。

**退出条件**：
- [x] M1 全部核心需求在 `docs/requirements.md` 冻结为 `Accepted`。
- [x] 6 份基础架构 ADR 落盘（DSL 兼容、纯核多目标、HDR+开闭环、多进程扩核、退出码门禁、Native 优先 + npm/JS 分发与 `moonset` 治理）。
- [x] `moon check --target native/wasm-gc/js` 全仓库无预期外告警通过；`moonset status --verbose` 成功发现 `moonbit:unmbt/moontide` 与 `npm:@unmbt/moontide`。

---

## Milestone 1（`v0.1.0`）— MVP 最小闭环（已完成）

**目标**：替代基础 `hurl` + 基础 `oha`（单核、HTTP/1.1），跑通“一份 `.tide` 脚本既能 `check`/`test`，又能 `bench`”的端到端闭环。

**交付内容**：
- **`dsl`**：词法/语法解析（HTTP 请求、Header、JSON/Text/Form Body、`HTTP <status>`、`[Captures]`、`[Asserts]`、`[Options]`、`[Bench]`）、行列错误定位、静态检查 `check` 与基础格式化。
- **`engine`**：`{{var}}` 替换、`.env` / `--var` 注入、`uuid()`/`timestamp()`/`random_int()`、`status`/`header`/`cookie`/`jsonpath`/`body`/`bytes`/`sha256` 捕获及基础比较/字符串/类型/计数/耗时断言。
- **`stats`**：纯 MoonBit HDR Histogram（O(1) 内存、无损 `merge`）、全局与分步骤分位数、阈值门禁判定。
- **`transport` & `runner`**：基于 `core/async` 的 Native HTTP/1.1 + HTTPS Keep-Alive 客户端、基于 `core/async/http` (JS Fetch) 的 Node.js & Bun JS 后端传输适配、单/多文件顺序 `test`、单 URL 与多步 `.tide` 闭环并发 `bench`。
- **`reporter` & `cli` & `npm`**：终端摘要、版本化 JSON 报告、JUnit XML、完整退出码 `0/1/2/3`，以及通过 `moonset` 管理的 `@unmbt/moontide` JS 后端构建产物（`npx` / `bunx` 直接运行）。

**退出条件**：
- [x] 纯核 4 包（`dsl`/`engine`/`stats`/`reporter`）在 `native` / `wasm-gc` / `js` 全部通过 `moon test --deny-warn`。
- [x] 本地回环集成测试覆盖 `check`、`test`、`bench` 及退出码 `0/1/2/3`。
- [x] Native Release 单核本地回环 HTTP/1.1 Keep-Alive 吞吐达标（实测 Windows 单核 30,311 RPS >= 30,000 RPS）。

---

## Milestone 2（`v0.2.0`）— 实时 TUI 与完整断言生态（已完成）

**目标**：日常开发与压测体验追平并开始超越 `hurl` + `oha`。

**交付内容**：
- **`tui`**：基于 `unmbt/tui` 的 `bench` 实时终端仪表盘（进度条、实时 RPS Sparkline、O(1) 延迟直方图、分位表、状态码分布、错误流、分步骤/慢请求三视图，支持 `+`/`-` 动态调速、`Tab` 切视图、`p` 暂停、`q`/`Ctrl+C` 优雅退出）。
- **断言与数据源补齐**：纯核 target-agnostic XPath / CSS Selector（含 `attr`）、支持捕获组与量词的正则 `regex`/`matches`（兼容 `/.../` 字面量）、JSON Schema（Draft-07/2020-12 核心子集）、Cookie Jar 完整属性语义（`Secure`/`Path`/`Domain`/`Max-Age`/`cookie "name[Attr]"`）、`[MultipartFormData]` 文件上传、`base64`/`hex` 请求体与 `{{csv(...)}}` 数据驱动（全量纳入 `--file-root` `SEC-002` 沙箱）。
- **开环负载模型与 CI 报告**：支持 `-q`/`--rate` 开环恒定速率与 `--rate-distribution poisson` 泊松分布发包、`--warmup` 预热剔除、`-j`/`--jobs` 多文件并行测试，以及 **JUnit XML** 报告导出。

**退出条件**：
- [x] 开环 `--rate` 在服务端人为注入延迟场景下正确暴露排队延迟（通过 `runner/runner_m2_test.mbt` Coordinated Omission 验证测试）。
- [x] 非 TTY / CI 环境下自动降级关闭 TUI 并稳定输出终端摘要 / JSON / JUnit XML（通过 `cli/cli_integration_test.mbt` 验证）。

---

## Milestone 3（`v0.3.0`）— 多核性能突破与现代协议

**目标**：面向生产级高并发压测与现代流式架构测试。

**交付内容**：
- **Master-Worker 多进程压测（`--workers`）**：多进程隔离事件循环 + 200ms 增量压缩 HDR Histogram IPC 无损合并。
- **现代协议支持**：HTTP/2 多路复用（`--http2`）、SSE（Server-Sent Events，适配 AI/LLM 流式响应断言）与 WebSocket 消息收发断言。
- **交互式调试器**：`moontide tui <file.tide>` 分屏查看 Request/Response、单步调试、就地改变量重放与一键切换 `bench`。
- **交互式报告**：单文件独立 HTML 测试与压测报告（内嵌图表，可直接作为 CI Artifact 分享）。
- **npm 平台原生二进制可选包**：借助 `moonset` 多平台产物发布 DAG（`FR-022`），为 `@unmbt/moontide` 挂载 `@unmbt/moontide-<os>-<arch>` 原生二进制，实现 `npx` / `bunx` 默认 Native 满血加速 + JS 无缝回退。

**退出条件**：
- 8 核本地回环 HTTP/1.1 Keep-Alive 吞吐 >= 150,000 RPS；1 小时持续压测 RSS 稳定无泄漏。
- Master 合并的多 Worker 直方图与单进程等价样本在测试中无损一致。

---

## Milestone 4（`v1.0.0`）— 跨端生态与差异化壁垒

**目标**：充分释放 MoonBit 多后端编译优势，构建端到端 API 契约生态。

**交付内容**：
- **HTTP/3 (QUIC)** 测试与压测（`--http3`）。
- **内置 Mock Server**：`moontide mock <file.tide> --port 8080` 与 `[Mock]` 延迟/抖动扩展。
- **基线快照对比**：`test --record-baseline` 与 `test --diff` 结构化 JSON/响应差异高亮。
- **Web Playground & `moonx`**：将纯核编译至 JS/Wasm，上线零安装浏览器 Playground 与 `mooncakes.io` / `moonx` 沙盒分发。

**退出条件**：
- `v1.0.0` 公共 API（`pkg.generated.mbti`）与 JSON Schema v1 冻结稳定承诺。
- Linux / macOS / Windows 预编译二进制、Homebrew 与 `mooncakes.io` 自动化发布链路全部就绪。

---

## 明确暂缓项（Deferred）

- 桌面重型 GUI 客户端与云端托管 SaaS 服务。
- `libcurl` 绑定与冷门 `curl` 历史协议（FTP / SMTP / TELNET / GOPHER）。
- 非主流企业私有鉴权插件（如 AWS SigV4、Kerberos），待 v1.0 后按社区需求评估。
