# `.tide` / `.hurl` DSL 语法规范

> 状态：M1 核心子集 `Accepted`；M2–M4 扩展区块已定义契约并标记里程碑。

moontide 的核心 DSL 高度兼容 [Hurl](https://hurl.dev/docs/grammar.html) 纯文本语法（支持直接运行 `.hurl` 文件），并通过清晰的 `.tide` 扩展区块支持压测配置、契约校验与本地 Mock。

---

## 1. 文件结构

一个 `.tide` / `.hurl` 文件由一个或多个顺序执行的 **Entry（请求条目）** 组成，文件末尾（或全局头部）可附带可选的顶层 `[Bench]` 区块：

```ebnf
Document     := Trivia* Entry+ GlobalBenchSection? EOF
Entry        := RequestLine Header* RequestSection* Body? ResponseSpec?
RequestLine  := HttpMethod SP+ TemplateString EOL
Header       := HeaderName ':' SP* TemplateString EOL
ResponseSpec := HttpVersion SP+ StatusMatcher EOL ResponseSection* BodyMatcher?
```

- 注释以 `#` 开头至行尾（字符串/JSON 字面量内部的 `#` 不作注释处理）。
- 支持 `\n` 与 `\r\n` 行尾；空行用于分隔请求体或可读排版。

---

## 2. 请求定义（Request）

### 2.1 HTTP 方法与 URL

- 支持标准方法：`GET`、`HEAD`、`POST`、`PUT`、`DELETE`、`CONNECT`、`OPTIONS`、`TRACE`、`PATCH`，以及自定义大写扩展方法。
- URL 支持模板变量插值，如 `{{base_url}}/api/v1/orders/{{order_id}}`。

### 2.2 请求区块（Request Sections）

| 区块 | 作用 | 里程碑 |
|---|---|:---:|
| `[QueryStringParams]` | 以 `key: value` 声明 URL 查询参数（自动 URL 编码） | M1 |
| `[FormParams]` | `application/x-www-form-urlencoded` 表单键值对 | M1 |
| `[MultipartFormData]` | `multipart/form-data` 字段与 `file,path;` 上传 | M2 |
| `[Cookies]` | 附加到本次请求的显式 Cookie | M2 |
| `[BasicAuth]` | `username: password` 自动生成 Basic Auth 头 | M1 |
| `[Options]` | Entry 级覆盖运行选项（见第 6 节） | M1–M2 |

### 2.3 请求体（Body）

支持以下 6 种请求体格式：
1. **JSON**：以 `{` 或 `[` 开头的 JSON 文本（支持在字符串与值位置使用 `{{var}}`）。
2. **多行文本 / XML / GraphQL**：三引号 ```` ``` ````（可附带语言提示如 ```` ```graphql ````、```` ```xml ````）。
3. **二进制 / 外部文件引用**：`file,path/to/payload.bin;`（受 `SEC-002` 路径沙箱约束）。
4. **Base64 / Hex 字面量**：`base64,...;`、`hex,...;`（M2）。

---

## 3. 模板表达式与内置动态函数

模板语法采用双大括号 `{{ expr }}`，支持普通变量引用与压测友好型内置函数：

| 表达式 | 说明 | 确定性注入 | 里程碑 |
|---|---|---|:---:|
| `{{var_name}}` | 读取 CLI `--var`、`.env` 或前序 `[Captures]` 捕获的变量 | 纯查表 | M1 |
| `{{uuid()}}` | 生成 UUID v4 字符串 | 通过 `Rng` 注入 | M1 |
| `{{timestamp()}}` | 当前 Unix 毫秒时间戳（`timestamp_s()` 返回秒） | 通过 `Clock` 注入 | M1 |
| `{{random_int(min, max)}}` | 生成闭区间 `[min, max]` 随机整数 | 通过 `Rng` 注入 | M1 |
| `{{csv("users.csv")}}` / `{{csv("users.csv", "email")}}` | 按 VU 轮询读取 CSV 数据行或指定列 | 预加载只读表 | M2 |

- 若需字面输出 `{{`，可使用转义 `\{{`。
- 在纯核 `engine` 中，所有动态函数均通过 `EvalEnv`（含 `Clock`、`Rng` 与预加载数据集）求值，严禁直接调用系统随机数或系统时钟。

---

## 4. 响应校验、捕获与断言

### 4.1 状态行匹配

```hurl
HTTP 200          # 匹配任意 HTTP 版本 + 200
HTTP/1.1 201      # 精确匹配 HTTP/1.1 + 201
HTTP/2 200        # 精确匹配 HTTP/2 + 200 (M3)
HTTP *            # 匹配任意状态码
HTTP 2xx          # Moontide 扩展：匹配 200..=299 区间状态码
```

### 4.2 `[Captures]` 捕获器

语法：`variable_name: <query> [<filter>...]`

| Query | 语法示例 | 返回类型 | 里程碑 |
|---|---|---|:---:|
| `status` | `code: status` | `Int` | M1 |
| `header` | `req_id: header "X-Request-Id"` | `String` | M1 |
| `cookie` | `sid: cookie "JSESSIONID"` | `String` | M1 |
| `jsonpath` | `token: jsonpath "$.data.token"` | `Json` / 标量 | M1 |
| `body` | `raw: body` | `String` | M1 |
| `bytes` | `raw_bytes: bytes` | `Bytes` | M1 |
| `sha256` | `digest: sha256` | `String` (hex) | M1 |
| `regex` | `ver: regex "v([0-9]+)"` | `String` | M2 |
| `xpath` | `title: xpath "string(//title)"` | `String` / 标量 | M2 |
| `css` | `csrf: css "meta[name=csrf]" attr "content"` | `String` | M2 |

### 4.3 `[Asserts]` 断言器

语法：`<query> [<filter>...] [not] <predicate> [<expected>]`

支持内置查询（除上述 Captures 外，额外支持 `duration` 毫秒耗时与 `certificate` 属性）及谓词：

| 类别 | 谓词 | 里程碑 |
|---|---|:---:|
| 比较 | `==`, `!=`, `>`, `>=`, `<`, `<=` | M1 |
| 字符串/集合 | `startsWith`, `endsWith`, `contains`, `includes`, `matches` (M2) | M1–M2 |
| 存在性与类型 | `exists`, `isEmpty`, `isString`, `isInteger`, `isFloat`, `isNumber`, `isBoolean`, `isCollection`, `isObject` | M1 |
| 聚合过滤器 | `count`（如 `jsonpath "$.items" count == 3`） | M1 |
| 契约扩展 | `jsonschema "schemas/order.schema.json"`（Moontide 扩展） | M2 |
| 流式扩展 | `sse` / `ws` 事件帧断言（Moontide 扩展） | M3 |

---

## 5. Moontide 扩展区块

### 5.1 `[Bench]` 压测配置区块（M1–M2）

可置于文件末尾，作为该脚本执行 `moontide bench <file.tide>` 时的默认压测参数；任意 CLI 参数（如 `-c`、`--rate`、`-z`、`--threshold`）优先级均高于 `[Bench]` 区块：

```hurl
[Bench]
concurrency: 50          # 闭环并发 VU 数（正整数）
duration: 30s            # 持续时间，支持 ms / s / m / h
requests: 10000          # 可选：总请求迭代数（与 duration 互斥或先到停止）
rate: 500/s              # 可选：开环恒定速率，如 500/s 或 30000/m (M2)
warmup: 3s               # 可选：预热时长，期间样本不计入最终统计 (M2)
workers: 4               # 可选：多进程 Worker 数 (M3)
assert: false            # 可选：压测期是否执行完整业务 [Asserts]
thresholds:
  p50 < 50ms
  p95 < 150ms
  p99 < 250ms
  p99.9 < 500ms
  error_rate < 0.1%
  rps >= 400
```

阈值语法：`<metric> <op> <value>`
- `<metric>`：`min` | `mean` | `p50` | `p75` | `p90` | `p95` | `p99` | `p99.9` | `max` | `error_rate` | `rps` | `step.<index>.p99`
- `<op>`：`<` | `<=` | `>` | `>=`
- `<value>`：耗时（`us`/`ms`/`s`）、百分比（`%`）或浮点数值。

### 5.2 `[Mock]` 响应模拟区块（M4）

用于 `moontide mock <file.tide>` 补充响应延迟、模板或故障注入配置：

```hurl
[Mock]
delay: 20ms
jitter: 5ms
```

---

## 6. `[Options]` 条目选项

| 选项 | 类型 | 默认值 | 说明 | 里程碑 |
|---|---|---|---|:---:|
| `name` | `String` | `step-<N>` | 为 Entry 指定人类可读名称（用于分步骤压测指标与报告） | M1 |
| `timeout` | `Duration` | `30s` | 单次请求超时时间 | M1 |
| `delay` | `Duration` | `0ms` | 执行该 Entry 前等待时长 | M1 |
| `retry` | `Int` | `0` | 失败重试次数（`-1` 表示无限直至超时） | M1 |
| `retry-interval` | `Duration` | `1s` | 每次重试间隔 | M1 |
| `location` | `Bool` | `false` | 是否自动跟随 3xx 重定向 | M1 |
| `insecure` | `Bool` | `false` | 是否跳过 TLS 证书校验（会在报告标记） | M1 |
| `variable` | `Key=Value` | — | Entry 级局部变量覆盖 | M1 |
| `http2` / `http3` | `Bool` | `false` | 显式启用 HTTP/2 (M3) 或 HTTP/3 (M4) | M3–M4 |

---

## 7. `.hurl` 兼容性矩阵

| `.hurl` 特性 | 兼容状态 | 说明 |
|---|:---:|---|
| 基本 HTTP 请求行 / Headers / JSON & Text Body | M1 完整支持 | 与 `.hurl` 语法一致 |
| `HTTP <status>` 响应行匹配 | M1 完整支持 | 额外支持 `2xx` 等区间匹配 |
| `[Captures]` (`status`/`header`/`cookie`/`jsonpath`/`body`/`bytes`/`sha256`) | M1 完整支持 | — |
| `[Asserts]` 数值/字符串/类型/计数断言 | M1 完整支持 | — |
| `[QueryStringParams]` / `[FormParams]` / `[BasicAuth]` | M1 完整支持 | — |
| `[Options]` (`retry`, `delay`, `timeout`, `location`, `insecure`) | M1 完整支持 | — |
| `xpath` / `css` / `regex` / `[MultipartFormData]` | M2 计划支持 | 依赖 `moonxml` 与 `regexp` |
| `cert` 证书细粒度字段断言 / `aws-sigv4` | Deferred | 视社区需求在后续版本评估 |
| `[Bench]` / `[Mock]` / `jsonschema` / 动态函数 | Moontide 扩展 | 纯 `.hurl` 工具忽略或不支持，建议扩展脚本使用 `.tide` 后缀 |
