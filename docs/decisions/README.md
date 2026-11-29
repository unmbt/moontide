# 架构决策记录（ADR）

ADR 文件记录影响多个里程碑的关键设计选择。修改已接受决策时必须新建 ADR，严禁直接覆写历史 ADR 正文。

- [ADR-001：高度兼容 `.hurl` 的 `.tide` 扩展 DSL](001-hurl-compatible-tide-dsl.md)
- [ADR-002：Target-Agnostic 纯核与可替换 `Transport` Trait](002-target-agnostic-pure-core.md)
- [ADR-003：HDR Histogram 常数内存统计与闭环/开环双负载模型](003-hdr-histogram-and-open-closed-load.md)
- [ADR-004：Master-Worker 多进程压测与无损直方图 IPC 聚合](004-master-worker-multiprocess-bench.md)
- [ADR-005：确定性退出码契约（`0/1/2/3`）与 CI 性能门禁](005-exit-codes-and-ci-gating.md)
- [ADR-006：Native 优先 + npm 发布 JS 后端双模分发，以及 `moonset` 统一发版治理](006-native-first-and-npm-js-distribution.md)
