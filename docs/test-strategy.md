# 测试与验证策略

> 状态：Phase 0 规格驱动测试骨架已建立并纳入严格类型检查门禁；随 Milestone 1–4 推进逐步补齐实现与回环集成基准。

测试以 **SDD 需求 ID + 形式化 Spec 契约** 为核心驱动，确保每一条契约都有可自动验证的黑盒测试护航。

---

## 1. Spec 驱动测试组织（MoonBit SDD 规范）

每个核心包遵循统一的四文件测试契约结构：

- `<pkg>_spec.mbt`：只读形式化契约（`declare` 类型/函数声明 + 公开错误与领域结构），定义公共 API 边界。
- `<pkg>_easy_test.mbt`：基础正常路径黑盒测试（冒烟、基本语法/断言/分位数/报告输出）。
- `<pkg>_mid_test.mbt`：典型业务组合、边界条件、错误处理与跨步骤状态传递测试。
- `<pkg>_difficult_test.mbt`：复杂嵌套语法、极端延迟分布、直方图无损合并、脱敏安全与回归压力场景测试。

实现代码写入同包独立语义文件（如 `lexer.mbt`、`parser.mbt`、`histogram.mbt`），不破坏 `<pkg>_spec.mbt` 契约文件。

---

## 2. 测试分层矩阵

| 层次 | 覆盖内容 | 外部依赖 | 典型验证命令 |
|---|---|---|---|
| **Spec 类型门禁** | `*_spec.mbt` 契约完整性与黑盒测试签名编译校验 | 无 | `moon check --target native --deny-warn` |
| **纯核三端单测** | `dsl` / `engine` / `stats` / `reporter` 逻辑与 Golden 快照 | 零宿主 I/O | `moon test dsl engine stats reporter --target native` / `wasm-gc` / `js` |
| **假传输集成测试** | `runner` 多步捕获、Cookie 隔离、重试、重定向、阈值门禁 | 内存 `FakeTransport` | `moon test runner --target native` |
| **本地回环网络测试** | 真实 HTTP/1.1 Keep-Alive、TLS、Chunked、gzip、超时、连接池 | 本地临时回环服务 | `moon test transport --target native` |
| **CLI 黑盒验收** | `check` / `test` / `bench` 退出码 `0/1/2/3`、JSON/JUnit 信封、脱敏 | Release 二进制 | 集成测试脚本 |
| **性能与内存回归** | 单核 >= 30k RPS、8 核 >= 150k RPS、HDR O(1) 内存、冷启动 < 15ms | 本地回环打压靶机 | M1/M3 压测基准脚本 |

---

## 3. 需求到测试追踪映射

| 需求 ID | 核心测试文件与场景 |
|---|---|
| `FR-001` / `FR-004` | `dsl/dsl_easy_test.mbt`、`dsl/dsl_mid_test.mbt`、`dsl/dsl_difficult_test.mbt`（多 Entry、模板、错误行列定位、`[Bench]` 解析、格式化幂等） |
| `FR-002` / `FR-003` | `engine/engine_easy_test.mbt`、`engine/engine_mid_test.mbt`、`engine/engine_difficult_test.mbt`（变量插值、动态函数、JSONPath/Header/Cookie 捕获与多谓词断言） |
| `FR-007` / `FR-009` / `NFR-003` / `NFR-006` | `stats/stats_easy_test.mbt`、`stats/stats_mid_test.mbt`、`stats/stats_difficult_test.mbt`（HDR 分位数精度、多实例无损合并、阈值门禁、Worker IPC 编解码） |
| `FR-010` / `SEC-001` | `reporter/reporter_easy_test.mbt`、`reporter/reporter_mid_test.mbt`（Console/JSON/JUnit 渲染、Schema v1 信封、敏感头脱敏） |
| `FR-005` / `FR-006` / `FR-014` | `transport/transport_easy_test.mbt`、`runner/runner_easy_test.mbt`、`runner/runner_mid_test.mbt`（FakeTransport 多步执行、VU 隔离、重试与阈值退出码） |

---

## 4. 最小 Fixture 集规划

随 M1 实现落地时在 `fixtures/` 维护确定性夹具：

```text
fixtures/
├── basic-get.hurl            # 纯 .hurl 兼容基线
├── checkout-flow.tide        # 登录 -> 捕获 Token -> 创建订单 + [Bench] 阈值
├── invalid-syntax.tide       # 词法/语法错误行列定位夹具
├── missing-var.tide          # 静态检查未定义变量夹具
├── assert-failure.tide       # 多种断言失败输出对比夹具
└── bench-thresholds.tide     # 触发 Exit Code 3 性能门禁夹具
```

所有 Fixture 禁止依赖公网 URL、本机时区或非确定性随机输出。

---

## 5. 交付前强制检查清单

```bash
# 1. 严格多目标类型检查（零告警）
moon check --target native --deny-warn
moon check --target wasm-gc --deny-warn
moon check --target js --deny-warn

# 2. 单元测试（当包具备实现后）
moon test --target native
moon test dsl engine stats reporter --target wasm-gc

# 3. 公共接口与代码格式检查
moon info
moon fmt --check
```

- 每次变更公共 API 必须检查 `pkg.generated.mbti` 差异并确认无意外破坏。
- Snapshot 测试仅在规格明确变更时使用 `moon test --update` 并逐行审查 diff。
