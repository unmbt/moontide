# ADR-006：Native 优先 + npm 发布 JS 后端双模分发，以及 `moonset` 统一发版治理

- 状态：Accepted
- 日期：2026-11-29

## 背景

moontide 的核心领域层（`dsl`、`engine`、`stats`、`reporter`）已设计为 Target-Agnostic 纯核，支持编译到 `native`、`wasm-gc` 与 `js`。在分发与日常使用上同时存在两类诉求：

1. **极致性能与低冷启动（主力模式）**：压测工程师与高吞吐 CI 流水线需要 `<15ms` 冷启动、精确 DNS/TCP/TLS 阶段耗时拆解与 `150k+ RPS` Master-Worker 多进程打压能力，必须依靠 Native 二进制。
2. **零门槛触达 Node.js / Bun / TS 生态**：海量全栈与前端团队习惯直接使用 `npx` / `bunx` 零安装运行工具，或在 Vitest / Jest / Playwright 中直接 `import` 编程 SDK。

同时，仓库包含 MoonBit 模块（`moonbit:unmbt/moontide`）与 npm 包（`npm:@unmbt/moontide`）两个生态，需要单一事实源统一管理版本号、Changelog 与发布顺序。

## 决策

1. **Native 优先 + JS 后端无缝回退（`@unmbt/moontide`）**：
   - npm 包 `@unmbt/moontide`（位于 `npm/`）同时承载 CLI（`moontide` / `mt`）与 JS/TS SDK 导出。
   - CLI 启动器 [npm/bin/moontide.mjs](../../npm/bin/moontide.mjs) 默认按 **Native 优先** 策略解析：若环境变量 `MOONTIDE_NATIVE_BIN` 或对应平台可选包 `@unmbt/moontide-<os>-<arch>` 存在（且未设置 `MOONTIDE_BACKEND=js`），直接拉起原生二进制；否则自动无缝回退至 MoonBit JS 后端编译产物在 Node.js (>= 20) / Bun 上运行。
   - JS/TS 编程 SDK（`import ... from "@unmbt/moontide"`）直接暴露 MoonBit JS 后端编译出的纯核与异步 `runner`。
2. **双端统一异步 `Transport` 契约**：
   - `dsl`、`engine`、`stats`、`reporter` 保持纯同步、零宿主 I/O。
   - `transport::Transport::send` 与 `runner::run_test_document` / `run_bench_document` 统一采用 MoonBit `async` 契约：Native 侧对接 `moonbitlang/core/async`，Node.js / Bun 侧通过 JS FFI 对接 `node:http` / `node:https`（获取精确 DNS/TCP/TLS/TTFB 阶段耗时与 Keep-Alive）或 `fetch` Promise，避免维护两套业务调度逻辑。
3. **采用 `moonset` 统一混合 Workspace 治理**：
   - 在仓库根配置 `.changeset/config.json`（`experimental.mixedWorkspaces.mode = "unified"`），纳入 `moonbit:unmbt/moontide` 与 `npm:@unmbt/moontide`，通过 `fixed` 同步版本号与 `build` bridge 维护构建依赖顺序。
   - M3+ 引入各平台 Native 二进制可选包时，复用 `moonset` 的 `artifacts` 多平台发布 DAG（`FR-022`）完成校验与拓扑发布。

## 后果

- 开发者无论使用 `moon install`、GitHub Release 原生二进制，还是 `npx @unmbt/moontide` / `bunx @unmbt/moontide`，均能获得一致的 `.tide`/`.hurl` 语义、HDR 直方图统计与 `0/1/2/3` 退出码。
- 在 Node.js / Bun 纯 JS 回退模式下，功能测试、Mock 与中小规模压测完整可用；极限高并发（150k+ RPS）、超低冷启动及 HTTP/3 仍明确以 Native 为主力通道。
- 纯核与双端共用依赖必须确认支持 `js` 目标，严禁在纯核中引入仅限 Native C FFI 的依赖。
