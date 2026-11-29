# SDD 规约

## 1. 目标

moontide 采用 **Specification-Driven Development（SDD）**。规格文档与各包的 `*_spec.mbt` 形式化接口声明共同构成可评审、可追踪、可类型检查的产品契约，而不是实现完成后的事后说明书。

每个需求都必须清晰回答四个问题：

1. 输入是什么，合法与非法边界在哪里？
2. 成功时会观察到什么结果（输出、指标、退出码）？
3. 失败时如何归类与报告（错误码、诊断位置、脱敏与退出码）？
4. 用哪个规格测试或命令行验收证明它成立？

## 2. 追踪关系

```text
需求 ID -> 设计章节 / ADR -> *_spec.mbt 公共契约 -> 分级黑盒测试 -> 验证命令
```

需求 ID 命名规则：

- `FR-*`：功能需求（DSL、测试编排、压测引擎、TUI、协议、报告、Mock）。
- `NFR-*`：性能、内存复杂度、统计严谨性、多核扩展性与跨平台需求。
- `SEC-*`：安全边界、路径沙箱、凭据脱敏与进程调用约束。
- `API-*`：MoonBit 公共编程接口与多目标可移植性需求。
- `OPS-*`：打包分发、CI 门禁集成与发布运维需求。

## 3. 交付节奏

每个实现切片必须按以下顺序推进：

1. 将目标需求在 [需求规格](requirements.md) 中从 `Proposed` 推进至 `Accepted`，明确边界与验收条件。
2. 更新对应规格文档（`dsl-spec.md`、`commands.md`、`data-model.md`、`architecture.md` 等）；涉及跨阶段架构取舍时新建 ADR（禁止覆写历史 ADR）。
3. 在对应包完善 `*_spec.mbt` 只读契约与分级黑盒测试（`*_easy_test.mbt`、`*_mid_test.mbt`、`*_difficult_test.mbt`），先通过 `moon check --deny-warn`。
4. 在独立实现文件中编写代码（先完成纯核 `dsl`/`engine`/`stats`/`reporter`，再接入 `transport`/`runner`/`tui`/`cli`）。
5. 运行最窄测试与全量验证矩阵（`moon check --deny-warn`、多目标检查、`moon test`、`moon info`、`moon fmt --check`），将需求状态更新为 `Implemented` 并回写测试证据。

## 4. 不可变原则（v1 冻结）

以下规则属于 moontide v1 的设计不变量，任何里程碑均不得违背：

1. **纯核零宿主 I/O**：`dsl`、`engine`、`stats`、`reporter` 严禁依赖宿主机文件系统、网络 Socket、OS 进程、系统时钟或终端 TTY；随机性与时间通过显式参数/Trait 注入。
2. **静态命令零副作用**：`check`、`fmt --check` 与 `test --dry-run` 不得发起任何网络请求，也不得写盘。
3. **压测内存 O(1)**：延迟统计必须使用固定桶结构的 HDR Histogram，禁止保存每次请求的原始延迟样本数组（慢请求采样上限固定为有界环形缓冲）。
4. **统计诚实性**：明确区分闭环并发（`-c`）与开环恒定速率（`--rate`）；在压测模式下断言失败与网络错误必须分类统计，且不得被静默吞掉。
5. **退出码契约稳定**：`0`（通过）、`1`（参数或语法错误）、`2`（网络错误或断言失败）、`3`（压测性能阈值门禁未达标）。
6. **凭据不外泄**：默认报告与日志自动脱敏 `Authorization`、`Cookie`、`Set-Cookie` 及标记为 secret 的变量值。
7. **无 Shell 拼接**：Master 拉起 Worker 子进程或调用外部工具时，程序路径与参数数组严格分离，绝不构造 `sh -c` / `cmd /c` 字符串。
