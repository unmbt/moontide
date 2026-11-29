# moontide 开发与 SDD 协作指南

本项目是采用 **Specification-Driven Development（SDD）** 开发的 [MoonBit](https://docs.moonbitlang.com) **API 声明式测试与高并发压测一体化工具**（*Write once, test & benchmark everywhere*）。

> 核心原则：**先有契约，后有代码**。规格文档与各包 `*_spec.mbt` 接口声明是可评审、可追踪、可类型检查的产品契约，而非实现后的说明书。

## 1. 规格单一事实源（Source of Truth）

不要凭猜测修改行为，改动对应领域前必须先核对 `docs/` 下的权威契约：

| 变更范围 | 必读规格文档 |
|---|---|
| 产品背景、目标与里程碑全景 | [docs/PRD.md](docs/PRD.md)、[docs/roadmap.md](docs/roadmap.md) |
| SDD 流程与不可变原则 | [docs/sdd.md](docs/sdd.md)、[docs/README.md](docs/README.md) |
| 需求 ID、验收条件与当前状态 | [docs/requirements.md](docs/requirements.md) |
| `.tide` / `.hurl` DSL 语法与兼容矩阵 | [docs/dsl-spec.md](docs/dsl-spec.md) |
| CLI 子命令、参数、JSON 信封与退出码 | [docs/commands.md](docs/commands.md) |
| 核心领域模型、统计结构与不变量 | [docs/data-model.md](docs/data-model.md) |
| 包边界、多目标分层与多进程压测架构 | [docs/architecture.md](docs/architecture.md)、[docs/decisions/README.md](docs/decisions/README.md) |
| 编程 API 与 `Transport` / `Clock` 扩展边界 | [docs/api.md](docs/api.md) |
| 测试分层、Spec 测试、Fixture 与性能回归 | [docs/test-strategy.md](docs/test-strategy.md) |
| 常见问题与排障指南 | [docs/faq.md](docs/faq.md) |

## 2. SDD 五步交付流程

每个功能切片或缺陷修复均须按以下顺序推进：

1. **冻结需求边界**：在 [docs/requirements.md](docs/requirements.md) 确认或新增需求 ID（`FR-*` / `NFR-*` / `SEC-*` / `API-*` / `OPS-*`），明确输入边界、成功可观察结果、失败处理与验证命令，状态从 `Proposed` 推进到 `Accepted`。
2. **契约与 ADR 先行**：若涉及 DSL 语法、命令参数、JSON schema、数据模型或跨阶段决策，先更新 `docs/` 对应文档。修改已接受的设计决策时必须新建 ADR，严禁直接覆写历史 ADR。
3. **Spec 声明与纯核测试先行**：先在目标包维护 `*_spec.mbt` 形式化契约（`declare` 声明，视作只读契约）并编写黑盒测试（`*_easy_test.mbt` / `*_mid_test.mbt` / `*_difficult_test.mbt`），确认无宿主 I/O 的纯核包（`dsl` / `engine` / `stats` / `reporter`）同时通过 `native`、`wasm-gc` 与 `js` 编译检查，再在独立实现文件中落地逻辑并接入 `transport` / `runner` / `tui` / `cli`。
4. **严格门禁验证**：运行最窄测试后，必须通过与 CI 等效的严格检查（严禁用不带 `--deny-warn` 的 `moon check` 冒充通过）。
5. **回写证据与变更集**：在 [docs/requirements.md](docs/requirements.md) 更新状态（`Implemented`）与测试映射，运行 `moon info` 审查 `pkg.generated.mbti` 差异；面向用户的改动通过 `moonset add` 在 `.changeset/` 记录变更集（统一管理 `moonbit:unmbt/moontide` 与 `npm:@unmbt/moontide`），**严禁手工编辑 `.moonset/` 下的临时状态文件**。

## 3. 不可变设计原则、兼容性与安全红线

### 设计不变量（v1 冻结）

- **纯核零宿主 I/O（Multi-Target Core）**：`dsl`、`engine`、`stats`、`reporter` 不得引入文件系统、Socket、进程、系统时钟或终端 TTY 依赖，必须保持同步纯函数并同时通过 `native`、`wasm-gc` 与 `js` 检查。
- **`.hurl` 核心子集零迁移成本**：标准 `.hurl` 请求、Header、Body、HTTP 状态码、`[Captures]`、`[Asserts]`、`[Options]` 必须按兼容矩阵无损解析；Moontide 扩展（`[Bench]`、`[Mock]`、`jsonschema`、动态函数）不得破坏既有 `.hurl` 语义。
- **静态检查绝对只读**：`moontide check`、`moontide fmt --check` 与 `moontide test --dry-run` 绝不发起任何网络请求，也不修改目标脚本文件。
- **统计严谨且 O(1) 内存**：压测延迟统计必须基于 HDR Histogram，禁止在内存中缓存全量原始延迟数组；明确区分闭环并发（Closed Model）与开环恒定速率（Open Model / `--rate`），避免 Coordinated Omission 失真；多核 Worker 聚合必须无损合并直方图桶。
- **退出码契约稳定**：`0`（全部通过 / 满足性能阈值）、`1`（CLI 参数或 DSL 语法解析错误）、`2`（运行时网络错误或断言失败）、`3`（压测性能阈值未达标，用于 CI 性能门禁）。
- **机密隔离**：Token、Cookie、`Authorization` Header、`--var` 敏感变量与 `.env` 密钥不得明文落盘至默认 JSON/JUnit/HTML 报告或错误日志，除非用户显式传入脱敏豁免开关。

### 公共 API 零破坏约束

- `dsl`、`engine`、`stats`、`reporter`、`transport`、`runner` 及根包门面的公共接口以各包 `*_spec.mbt` 与 `pkg.generated.mbti` 为准。
- **禁止直接向已有 `pub(all) struct` 增删字段或破坏性修改已稳定公开函数签名**。增量扩展采用新增结构体、可选参数或新函数，并在提交前审查 `pkg.generated.mbti` 差异。

### 安全红线（`SEC-001` ~ `SEC-005`）

- Master-Worker 多进程启动必须使用可执行文件路径与参数数组，**禁止把用户输入拼接进 `sh -c` / `cmd /c`**。
- 文件体引用（如 `file,path;`）、CSV 数据源、JSON Schema 路径默认限制在工作目录或显式 `--file-root` 沙箱内，防止路径穿越读取任意宿主机文件。
- TLS 校验默认开启；仅在显式 `--insecure` 或 Entry `[Options] insecure: true` 时允许跳过证书校验，并在报告中醒目标记。
- HTTP 重定向默认不跨 Host 透传 `Authorization` / `Cookie` 等敏感头，避免凭据泄露。

## 4. 包架构与跨目标边界

```text
cmd/moontide ──▶ cli ──▶ runner (+ tui) ──▶ transport (Trait + Native/JS Impl)
                               │
                               ├──▶ engine ──▶ dsl
                               ├──▶ stats
                               └──▶ reporter ──▶ stats + engine
```

- **Target-Agnostic 纯核（严禁声明 `supported_targets = "native"`）**：
  - `dsl/`：词法分析、AST、`.hurl`/`.tide` 解析器、静态校验器、格式化器。
  - `engine/`：变量模板求值、内置动态函数接口（通过注入 `Rng`/`Clock` 保持确定性）、Capture 提取器与 Assert 求值引擎。
  - `stats/`：HDR Histogram、分位数计算、分步骤聚合、阈值门禁判定、Worker IPC 增量编解码。
  - `reporter/`：终端摘要、JSON、JUnit XML 与单文件 HTML 报告纯文本/结构化渲染器。
- **协议与异步调度抽象边界（跨目标）**：
  - `transport/`：纯异步 `Transport` Trait（`async fn send`）与 HTTP 请求/响应/耗时拆解模型；Native 侧对接 `core/async`，Node.js / Bun 侧通过 JS FFI 对接 `node:http` / `undici` / `fetch`。
  - `runner/`：跨目标异步功能测试编排与压测核心调度；Master-Worker 多进程协调、IPC 管道与 Native 文件/信号适配置于 `native` 专用文件。
- **Native CLI 与 npm 双模分发层**：
  - `tui/`：`bench` 实时 TUI 仪表盘与 `tui` 交互式单步调试器。
  - `cli/` & `cmd/moontide/`：Native CLI 参数解析、退出码映射与可执行入口。
  - `npm/`：`@unmbt/moontide` npm 包（Native 优先启动器 + MoonBit JS 后端回退 + JS/TS SDK），与根 `moon.mod` 由 `moonset` 统一治理（见 [ADR-006](docs/decisions/006-native-first-and-npm-js-distribution.md)）。

## 5. MoonBit 编码与测试约定

- 代码采用 block 风格，每个顶层块使用 `///|` 分隔。
- 规格驱动包中，`*_spec.mbt` 保存形式化契约（`declare` 声明 + 公开错误/数据结构），**实现代码写在同包其他语义化文件中**（如 `lexer.mbt`、`parser.mbt`、`histogram.mbt`），不要破坏只读契约文件。
- 使用 `moon ide`（`doc`、`peek-def`、`outline`、`find-references`）进行精确 API 发现与导航。
- 优先使用 `assert_eq` 与 `debug_inspect` / `json_inspect` 编写黑盒测试；仅在规格明确变更时执行 `moon test --update`。
- 异步函数遵循 MoonBit 现代语义：无 `await` 关键字，默认 `raise`，仅在禁止抛出时显式标注 `noraise`。

## 6. 强制验证矩阵

本地验证必须对齐 CI 严格门禁：

```bash
# 基础必跑（每次提交前）
moon check --target native --deny-warn
moon info && moon fmt --check
```

按改动范围追加以下专项验证：

| 改动内容 | 必须执行的验证命令 |
|---|---|
| Target-Agnostic 纯核（`dsl/`、`engine/`、`stats/`、`reporter/`） | `moon check --target wasm-gc --deny-warn` 与 `moon check --target js --deny-warn`（实现后补跑对应 `moon test`） |
| 已有实现的包 | `moon test --target native`（纯核同时跑 `moon test --target wasm-gc`） |
| CLI / `runner/` / `transport/` | `moon build --target native --release` 与本地回环集成测试 |
| `moon.mod`、`npm/package.json` 或公共 API | `moon info` 检查 `pkg.generated.mbti` 差异，并执行 `moonset status --verbose` 验证混合 workspace 契约 |
