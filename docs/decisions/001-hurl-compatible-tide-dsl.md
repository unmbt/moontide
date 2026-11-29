# ADR-001：高度兼容 `.hurl` 的 `.tide` 扩展 DSL

- 状态：Accepted
- 日期：2026-11-29

## 背景

API 声明式测试领域已经存在成熟的纯文本语法 `.hurl`。若从零发明一套不兼容的新 DSL，会显著提高团队迁移成本；但单纯照搬 `.hurl` 又无法表达压测配置（并发、恒定 QPS、预热、性能阈值）与本地 Mock 语义。

## 决策

1. 将 `.hurl` 高频核心子集（请求行、Header、Body、状态码匹配、`[Captures]`、`[Asserts]`、`[Options]`）作为 moontide DSL 的一等兼容子集，支持直接执行 `.hurl` 文件。
2. 以显式扩展区块（`[Bench]`、`[Mock]`）、扩展断言（`jsonschema`、流式断言）及压测动态函数（`{{uuid()}}`、`{{timestamp()}}`、`{{random_int(a,b)}}`、`{{csv(...)}}`）定义 `.tide` 超集。
3. M1 优先覆盖 80% 最高频 `.hurl` 语法并在 [DSL 规范](../dsl-spec.md) 中公开维护兼容性矩阵，按需逐步补齐长尾语法。

## 后果

- 既有 `hurl` 用户可几乎零成本迁移；同一份脚本同时用于 `test` 与 `bench`。
- 词法与语法解析器需小心隔离普通文本与扩展区块边界，并通过 Golden 测试守住兼容性不退化。
