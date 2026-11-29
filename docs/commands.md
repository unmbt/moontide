# CLI 命令契约

> 状态：全局选项、退出码与 `check` / `test` / `bench` 核心参数已冻结（`Accepted`）；`fmt` / `tui` / `mock` 处于设计冻结前预览（`Proposed`）。

CLI 主命令为 `moontide`，发布包同时提供可选短别名 `mt`。

```text
moontide (mt) <COMMAND> [OPTIONS]
```

所有子命令支持以下全局选项：

| 选项 | 说明 | 默认值 |
|---|---|---|
| `-v, --verbose` | 输出请求/响应摘要与断言详情 | `false` |
| `--very-verbose` | 输出完整请求/响应头、TLS 信息与 DNS/TCP/TLS/TTFB/Transfer 分阶段耗时 | `false` |
| `--var <KEY=VALUE>` / `--variable <KEY=VALUE>` | 注入模板变量（可多次指定，兼容 `hurl`） | — |
| `--env-file <PATH>` | 从 `.env` 文件加载变量（命令行 `--var` 覆盖 `.env`） | — |
| `--file-root <DIR>` | 限制 `file,path;` / CSV / JSON Schema 读取根目录（安全沙箱） | 当前工作目录 |
| `--color <auto\|always\|never>` | 控制 ANSI 彩色输出；非 TTY 或 `NO_COLOR` 存在时 `auto` 自动关闭 | `auto` |
| `-h, --help` | 输出命令帮助 | — |
| `-V, --version` | 输出版本号与目标平台信息 | — |

---

## 1. 命令总览

| 命令 | 定位 | 网络请求 | 默认写盘 | 里程碑 |
|---|---|:---:|:---:|:---:|
| `check` | 静态语法与变量引用校验 | 否 | 否 | M1 |
| `test` | 多步 API 功能测试与断言（平替 `hurl`） | 是 | 否（除非指定报告/基线） | M1–M2 |
| `bench` | 单接口与多步场景高并发压测（平替并超越 `oha`） | 是 | 否（除非指定报告） | M1–M3 |
| `fmt` | 格式化 `.tide` / `.hurl` 脚本 | 否 | 可选（`--write`） | M1–M2 |
| `tui` | 交互式分屏 API 调试器 | 是 | 否 | M3 |
| `mock` | 基于 `.tide` 契约拉起本地 Mock HTTP 服务 | 本地监听 | 否 | M4 |

---

## 2. `check`

```text
moontide check <FILES...> [--var KEY=VALUE ...] [--env-file PATH]
  [--strict-vars] [--output human|json]
```

- **行为**：解析所有匹配文件并执行静态分析（语法完整性、重复区块检测、阈值语法合法性、`[Bench]` 参数范围、未绑定变量检查）。
- **不变量**：绝不发起网络请求，绝不修改任何文件。
- **退出码**：全部合法返回 `0`；存在语法错误或静态校验失败返回 `1`。

---

## 3. `test`

```text
moontide test <FILES...> [OPTIONS]
```

核心参数（兼容 `hurl` 高频习惯）：

| 参数 | 说明 | 默认值 | 里程碑 |
|---|---|---|:---:|
| `--jobs <N>` / `-j <N>` | 文件间并行执行数（单文件内 Entry 始终严格顺序执行） | `1` | M1–M2 |
| `--fail-fast` | 任一文件断言或网络失败后立即终止剩余文件 | `false` | M1 |
| `--retry <N>` | 全局默认重试次数（可被 Entry `[Options]` 覆盖） | `0` | M1 |
| `--retry-interval <DUR>` | 全局默认重试间隔 | `1s` | M1 |
| `--connect-timeout <DUR>` / `--max-time <DUR>` | 连接超时与单请求总超时 | `10s` / `30s` | M1 |
| `-L, --location` | 全局默认自动跟随重定向 | `false` | M1 |
| `-k, --insecure` | 跳过 TLS 证书校验（报告中标记警告） | `false` | M1 |
| `--proxy <URL>` | 指定 HTTP/HTTPS 代理 | 环境变量 | M1 |
| `--dry-run` | 仅解析并展开请求计划，不实际发送请求 | `false` | M1 |
| `--report-json <PATH\|->` | 导出版本化 JSON 测试报告（`-` 输出到 stdout） | — | M1 |
| `--report-junit <PATH>` | 导出 JUnit XML 报告（GitHub Actions / GitLab CI 兼容） | — | M2 |
| `--report-html <PATH>` | 导出单文件交互式 HTML 报告 | — | M3 |
| `--record-baseline <DIR>` / `--diff <DIR>` | 记录基线响应快照 / 对比基线差异 | — | M4 |

**退出码**：`0` 全部通过；`1` 参数/语法错误；`2` 网络错误或断言失败。

---

## 4. `bench`

```text
# 极速单接口模式（兼容 oha 习惯）
moontide bench <URL> [-c <N>] [-z <DUR> | -n <COUNT>] [-q <QPS>]
  [-m <METHOD>] [-H <"K: V"> ...] [-d <BODY>] [OPTIONS]

# 多步场景模式
moontide bench <FILE.tide | FILE.hurl> [OPTIONS]
```

核心参数：

| 参数 | 说明 | 默认值 | 里程碑 |
|---|---|---|:---:|
| `-c, --concurrency <N>` | 闭环并发虚拟用户（VU）数 | `50`（或 `[Bench]` 值） | M1 |
| `-z, --duration <DUR>` | 压测持续时间（如 `10s`、`1m`）；与 `-n` 互斥 | `10s`（或 `[Bench]` 值） | M1 |
| `-n, --requests <COUNT>` | 压测总迭代次数（单 URL 为请求数，场景为完整链路次数） | — | M1 |
| `-q, --rate <QPS>` | 开环恒定发送速率（如 `500` 或 `500/s`）；启用开环模型 | 关闭（闭环） | M2 |
| `--rate-distribution <const\|poisson>` | 开环发包间隔分布（恒定间隔或泊松分布） | `const` | M2 |
| `--warmup <DUR>` | 预热时间（期间请求不计入直方图与阈值统计） | `0s` | M2 |
| `--workers <N>` | Master-Worker 多进程 Worker 数量（`auto` 取 CPU 核数） | `1` | M3 |
| `--assert` | 压测期间开启完整 `[Asserts]` 业务断言校验 | `false` | M1 |
| `--threshold <EXPR>` | 追加/覆盖性能门禁阈值（如 `p99<250ms`，可多次指定） | `[Bench]` 阈值 | M1–M2 |
| `-m, --method <METHOD>` | 单 URL 模式 HTTP 方法 | `GET` | M1 |
| `-H, --header <"K: V">` | 单 URL 模式请求头（可多次指定） | — | M1 |
| `-d, --data <BODY>` | 单 URL 模式请求体 | — | M1 |
| `--http2` / `--http3` | 显式启用 HTTP/2 (M3) 或 HTTP/3 (M4) | `false` | M3–M4 |
| `--no-tui` | 关闭实时 TUI 面板（非 TTY 或 `CI=true` 自动关闭） | 自动 | M2 |
| `--report-json <PATH\|->` | 导出机器可读 JSON 压测报告（含 HDR 分位数与分步骤指标） | — | M1 |
| `--report-html <PATH>` | 导出单文件交互式 HTML 压测报告 | — | M3 |

### 实时 TUI 热键契约（M2）

| 按键 | 行为 |
|:---:|---|
| `+` / `=` | 动态上调目标 QPS（开环）或并发数（闭环） |
| `-` | 动态下调目标 QPS（开环）或并发数（闭环） |
| `Tab` | 在「全局概览 / 分步骤拆解 / 慢请求采样详情」三个视图间轮换 |
| `p` | 暂停/恢复 TUI 画面刷新（后台压测持续运行） |
| `q` / `Ctrl+C` | 优雅停止发包、汇总所有 Worker 最终直方图并输出完整摘要 |

**退出码**：`0` 压测完成且全部阈值满足；`1` 参数/语法错误；`2` 压测无法启动或致命配置/连接故障；`3` 性能指标违反任一 `threshold`（CI 性能门禁失败）。

---

## 5. `fmt` / `tui` / `mock`

### `fmt`（M1–M2）

```text
moontide fmt <FILES...> [--write | --check]
```

- 默认向 stdout 输出格式化结果；`--write` 原子覆写原文件；`--check` 存在格式差异时退出 `1`（用于 CI lint）。

### `tui`（M3）

```text
moontide tui <FILE.tide> [--var KEY=VALUE ...] [--env-file PATH]
```

- 左侧步骤树，右侧分屏展示 Request / Response 与 Captures / Asserts 状态。
- 支持单步运行、就地修改变量重放以及一键以当前脚本进入 `bench` 试压。

### `mock`（M4）

```text
moontide mock <FILE.tide> [--host 127.0.0.1] [--port 8080] [--var KEY=VALUE ...]
```

- 根据脚本中声明的路由、HTTP 状态码、响应头与响应体启动本地 Mock HTTP 服务。

---

## 6. JSON 报告信封契约（Schema v1）

所有 `--report-json` 输出遵循统一顶层版本化信封，禁止破坏既有字段语义（只允许向后兼容追加可选字段）：

```json
{
  "schemaVersion": 1,
  "tool": "moontide",
  "mode": "test | bench | check",
  "generatedAt": "2026-11-29T12:00:00Z",
  "exitCode": 0,
  "summary": {},
  "steps": [],
  "thresholds": [],
  "diagnostics": []
}
```
