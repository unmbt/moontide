# 常见问题与排障指南（FAQ）

## 1. 定位与选型

### Q: moontide 和 `hurl`、`oha`、`k6` 有什么区别？

| 工具 | 擅长领域 | moontide 的融合与差异化 |
|---|---|---|
| `hurl` | 纯文本多步功能测试与断言 | 高度兼容 `.hurl` 核心语法，零迁移成本；摆脱 `libcurl` 重绑定，且直接支持将同一脚本用于高并发压测 |
| `oha` | 单接口极速压测 + 实时 TUI | 保留一行 URL 起压测与实时 TUI 体验，新增多步有状态链路压测、分步骤 P99 指标与运行中 `+`/`-` 动态调速 |
| `k6` | 脚本化有状态场景压测 | 无需为压测另写 JS 脚本，直接复用声明式 `.tide`/`.hurl` 文件，同时提供零依赖原生二进制与 Wasm/JS 纯核 |

### Q: 已有的 `.hurl` 文件可以直接用 moontide 跑吗？

可以。M1 优先覆盖 80% 最高频 `.hurl` 语法（HTTP 请求行、Header、JSON/Text/Form Body、状态码匹配、`[Captures]`、`[Asserts]`、`[Options]`），完整支持列表见 [DSL 规范兼容性矩阵](dsl-spec.md#7-hurl-兼容性矩阵)。只有在用到 `[Bench]`、`[Mock]`、`jsonschema` 或压测动态函数等扩展能力时才建议使用 `.tide` 后缀。

---

## 2. 压测原理与统计准确性

### Q: 为什么要区分闭环并发（`-c`）与开环速率（`--rate`）？

- **闭环并发（Closed Model）**：固定 `N` 个虚拟用户，每个用户收到上一个响应后才发下一个请求。当服务端变慢时，压测端会自动“慢下来等响应”，掩盖真实排队延迟（即著名的 **Coordinated Omission** 失真）。
- **开环恒定速率（Open Model / `--rate`）**：按固定 QPS 或泊松分布准时发包，即使服务端变慢仍按计划到达，能够真实暴露队列堆积与 P99/P99.9 尾延迟。

建议：探索系统最大饱和吞吐时用 `-c`，验收 SLA 尾延迟门禁时用 `--rate`。

### Q: 为什么不用数组存所有请求延迟再排序算 P99？

如果 100,000 RPS 压测运行 1 小时，原始样本高达 `3.6 × 10^8` 条，仅 `Int64` 数组就需要近 3 GB 内存且排序停顿严重。moontide 使用 **HDR Histogram**，以固定 O(1) 常数内存（约数十 KB）提供 3 位有效数字精度（<= 0.1% 误差）的分位数，并支持多进程无损合并。

### Q: 为什么采用 Master-Worker 多进程（`--workers`）而不是单进程多线程？

当前 MoonBit Native 后端的引用计数（RC）非原子且不提供共享内存多线程，单进程 `core/async` 事件循环只能跑满单核。采用 Master-Worker 多进程架构后，每个 Worker 独享单核事件循环与本地 HDR Histogram，每 200ms 通过 IPC 管道回传压缩增量直方图由 Master 无损合并，既绕开并发内存安全隐患，又能随 CPU 核数扩展吞吐。

---

## 3. CI/CD 与安全

### Q: CI 流水线中如何区分“接口功能坏了”和“性能退化了”？

直接判断进程退出码：
- `0`：全部通过且满足性能阈值；
- `1`：命令行参数错误或 `.tide`/`.hurl` 语法错误；
- `2`：网络故障或业务断言失败；
- `3`：业务跑通但违反 `[Bench] thresholds` / `--threshold`（例如 `p99 >= 250ms`）。

### Q: 压测报告里会泄露我的 `Authorization` Token 或 Cookie 吗？

不会。`reporter` 默认对 `Authorization`、`Proxy-Authorization`、`Cookie`、`Set-Cookie` 及标记为 secret 的变量执行自动脱敏（`SEC-001`）。

### Q: Node.js / Bun 直接通过 npm 运行 `@unmbt/moontide` 和 Native 二进制有什么区别？

`@unmbt/moontide` 采用 **Native 优先 + MoonBit JS 后端无缝回退** 架构（详见 [ADR-006](decisions/006-native-first-and-npm-js-distribution.md)）：
- 存在匹配的平台预编译原生二进制时，自动执行 Native 二进制（`<15ms` 冷启动、`150k+ RPS` 极限多核吞吐、HTTP/3 完整支持）；
- 无预编译原生二进制、设置 `MOONTIDE_BACKEND=js` 或在 TypeScript/Vitest 中直接 `import` 时，运行由 MoonBit JS 后端编译出的同一套纯核与异步 `runner`，`check` / `test` / `bench` / `mock` 功能语义、HDR 直方图与退出码 `0/1/2/3` 保持完全一致。

---

## 4. 本地开发排障

### Q: 为什么运行 `moon test` 时 Spec 骨架报未实现？

在 Phase 0（规格冻结阶段），核心包中的 `*_spec.mbt` 使用 `declare` 形式化声明冻结 API 契约，此时应运行：

```bash
moon check --target native --deny-warn
moon check --target wasm-gc --deny-warn
moon check --target js --deny-warn
```

来验证契约与黑盒测试的类型正确性。待各包在 Milestone 1 补齐实现文件后，即可执行 `moon test` 跑通全部测试。
