# ADR-002：Target-Agnostic 纯核与可替换 `Transport` Trait

- 状态：Accepted
- 日期：2026-11-29

## 背景

MoonBit 具备同时编译到 Native、Wasm (`wasm-gc`) 与 JS 的多后端优势，但底层异步网络运行时 `moonbitlang/core/async` 目前主要面向 Native 且仍在演进。若业务逻辑直接耦合宿主机 Socket/文件/时钟 API，将导致难以单测、难以跟进运行时变更，并丧失 Wasm/JS 复用的独特优势。

## 决策

1. 将 `dsl`、`engine`、`stats`、`reporter` 严格限定为 **Target-Agnostic 纯计算核心**，严禁声明 `supported_targets = "native"`，严禁直接访问文件系统、网络、环境变量、系统时钟或系统随机源。
2. 在 `transport` 包定义跨目标 `Transport` Trait；Native 侧通过适配层对接 `core/async`（及后续 `moonhttp`/`moonquic`），Web Playground 对接浏览器 Fetch，单元测试注入内存 `FakeTransport`。
3. `engine` 内的时间、随机数与 CSV 数据访问通过 `DynamicHooks` 显式注入。

## 后果

- 纯核四包天然通过 `native` / `wasm-gc` / `js` 三端验证，单测快且 100% 确定性。
- 隔离了 `core/async` 上游 API 变更的爆炸半径，为 M4 的 Web Playground 与 `moonx` 沙盒分发铺平道路。
- 需要维护一层薄抽象（`Transport` 与 `DynamicHooks`），但整体代码边界更清晰。
