# moontide 文档与规范

> 状态：Phase 0（SDD 规格冻结与形式化契约阶段）已完成，全套规格文档、ADR 与各包 `*_spec.mbt` 接口契约及黑盒测试骨架已通过严格类型检查；Milestone 1（`v0.1.0` MVP）即将进入实现。
>
> 本目录是 moontide 的规格、设计和交付契约。实现尚未开始前，需求 ID、DSL 语法、命令契约与数据不变量优先于代码；实现过程中必须回写状态和验证证据。

## 阅读顺序

1. [产品需求文档 PRD](PRD.md)：产品定位、行业痛点、核心原则、生态选型与里程碑全景。
2. [SDD 规约](sdd.md)：Specification-Driven Development 规则、追踪链条、交付节奏与不可变原则。
3. [需求规格](requirements.md)：可验收的 `FR-*` / `NFR-*` / `SEC-*` / `API-*` / `OPS-*` 需求矩阵与当前状态。
4. [DSL 语法规范](dsl-spec.md)：`.tide` / `.hurl` 词法、语法、模板函数、捕获/断言、`[Bench]`/`[Mock]` 与兼容矩阵。
5. [命令契约](commands.md)：`test`、`bench`、`tui`、`check`、`fmt`、`mock` 参数、输出格式与退出码 `0/1/2/3`。
6. [数据模型](data-model.md)：AST、执行上下文、HTTP 耗时拆解、HDR Histogram 与 Worker IPC 帧结构。
7. [系统架构](architecture.md)：多目标分层、包依赖边界、`Transport` 抽象、Master-Worker 多进程与风险应对。
8. [编程 API](api.md)：`@moontide/*` 公共库门面、`Transport`/`Clock`/`Rng` 注入接口与稳定性承诺。
9. [测试策略](test-strategy.md)：Spec 驱动测试（`*_spec.mbt` + 分级黑盒测试）、多目标检查、Fixture 与性能回归基线。
10. [路线图 Roadmap](roadmap.md)：Phase 0 及 Milestone 1–4 交付目标与退出条件。
11. [常见问题与排障 FAQ](faq.md)：与 `hurl`/`oha`/`k6` 的对比、开环压测原理、多进程扩核与常见报错排查。

架构设计决策记录在 [decisions/](decisions/README.md)；需求验收追踪见 [需求规格](requirements.md)。

## SDD 工作规则

- 每个能力先建立带 ID 的需求（`FR-*`、`NFR-*`、`SEC-*`、`API-*`、`OPS-*`），再落文档契约、ADR、`*_spec.mbt` 声明与黑盒测试。
- 代码只能实现已接受（`Accepted`）的契约；发现实现与契约不一致时，先更新规格并记录 ADR。
- 纯核包（`dsl`、`engine`、`stats`、`reporter`）必须在无文件系统、无网络、无系统时钟的情况下独立测试，并同时通过 `native`、`wasm-gc`、`js` 目标校验。
- CLI 的人类输出、JSON/JUnit/HTML 报告和退出码均属于公共接口；CI 集成脚本只依赖版本化 JSON 与退出码，不解析彩色人类文本。
- 本地提交前必须通过与 CI 等效的严格门禁：`moon check --target native --deny-warn` 与纯核跨目标检查，不得用无 `--deny-warn` 的检查冒充通过。

## 状态标记

| 标记 | 含义 |
|---|---|
| `Proposed` | 已提出，尚未冻结（通常属于后续里程碑） |
| `Accepted` | 边界与契约已冻结，可进入实现 |
| `Implemented` | 已实现并具备可复现验证证据 |
| `Deferred` | 明确延后，有替代方案或上游依赖 |
| `Rejected` | 明确不纳入产品范围 |

## 当前基线

- **工具链**：`moon 0.1.20261126`（2026-11 本地验证）。
- **默认目标**：`native`（主力高性能 CLI 与 Master-Worker 压测引擎）；纯核包不设 `supported_targets` 限制，保持 `native` + `wasm-gc` + `js` 三端兼容。
- **异步与网络**：通过 `transport` 包隔离底层网络运行时，Native 默认对接 `moonbitlang/core/async` 并在后续阶段按需接入 `moonhttp` / `moonquic`。
- **规格契约机制**：各核心包通过 `*_spec.mbt` 的 `declare` 形式化声明与 `*_easy_test.mbt` / `*_mid_test.mbt` / `*_difficult_test.mbt` 黑盒测试先行冻结 API。
