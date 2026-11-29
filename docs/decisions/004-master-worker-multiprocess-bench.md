# ADR-004：Master-Worker 多进程压测与无损直方图 IPC 聚合

- 状态：Accepted
- 日期：2026-11-29

## 背景

当前 MoonBit Native 后端的引用计数（RC）非原子且不提供共享内存多线程；单进程 `core/async` 事件循环受限于单个 CPU 核心，在极高并发回环压测中存在明显吞吐天花板。

## 决策

1. `moontide bench` 提供 `--workers <N>` 选项（默认 `1`；高负载时可手动指定或设为 `auto`）。
2. 当 `workers > 1` 时启用 **Master-Worker 多进程架构**：
   - Master 进程负责解析脚本、校验配置、均分目标并发/QPS、通过可执行文件路径 + 参数数组拉起子进程（禁止 shell 拼接，`SEC-003`）、每 `200ms` 聚合统计帧并驱动实时 TUI 与最终报告。
   - 每个 Worker 进程运行独立 `core/async` 事件循环与本地 `HdrHistogram`，周期发送紧凑的 `WorkerDeltaFrame`（含压缩增量直方图桶与状态码/错误增量计数）后清空本地增量窗口。
   - 实时 TUI 热键（`+`/`-` 动态调速、`q` 优雅退出）由 Master 通过控制通道广播至所有 Worker。

## 后果

- 在不依赖共享内存多线程的前提下安全突破单核上限，目标 8 核本地回环 >= 150,000 RPS。
- 每个 Worker 进程拥有独立堆与 RC，避免跨核缓存行争用与内存安全风险。
- 需要定义版本化的 `WorkerDeltaFrame` 编解码契约（在 `stats` 纯核中可无进程独立单元测试）。
