///|
fn m2_hooks() -> @engine.DynamicHooks {
  { now_ms: () => 1_700_000_000_000L, next_u64: () => 123456UL, }
}

///|
fn m2_response(
  status : Int32,
  headers : Array[(String, String)],
  body : String,
) -> @transport.HttpResponse {
  {
    protocol: @transport.HttpProtocol::Http11,
    status,
    headers,
    body: @utf8.encode(body),
    timing: @transport.TimingBreakdown::zero(),
  }
}

///|
test "FR-011 M2: regex captures and matches predicate with groups, alternation, and quantifiers" {
  let src =
    #|GET http://example.com/release
    #|HTTP 200
    #|[Captures]
    #|semver: regex "version=v([0-9]+\\.[0-9]+\\.[0-9]+)"
    #|channel: regex /(alpha|beta|stable)/
    #|[Asserts]
    #|body matches /v[0-9]{1,3}\.[0-9]{1,3}\.[0-9]{1,3}/
    #|body matches "^release: .+(beta|stable)$"
    #|body not matches "^error:"
  let doc = @dsl.parse_document(src, file="re.tide")
  let ctx = @engine.EvalContext::new()
  let resp = m2_response(200, [], "release: version=v2.14.0 channel=beta")
  let ev = @engine.evaluate_entry(doc.entries[0], resp, ctx)
  assert_true(ev.passed)
  assert_eq(ev.captures.get("semver"), Some(@engine.Value::Str("2.14.0")))
  assert_eq(ev.captures.get("channel"), Some(@engine.Value::Str("beta")))
}

///|
test "FR-011 M2: xpath and css selector queries on HTML/XML responses" {
  let html =
    #|<!DOCTYPE html>
    #|<html>
    #|  <head>
    #|    <title>  Moontide   Dashboard  </title>
    #|    <meta name="csrf" content="tok_98765">
    #|  </head>
    #|  <body>
    #|    <div id="main">
    #|      <ul class="items">
    #|        <li data-id="1" class="item active">First</li>
    #|        <li data-id="2" class="item">Second</li>
    #|        <li data-id="3" class="item">Third</li>
    #|      </ul>
    #|      <a href="https://moontide.dev/docs">Docs</a>
    #|    </div>
    #|  </body>
    #|</html>
  let src =
    #|GET http://example.com/page
    #|HTTP 200
    #|[Captures]
    #|csrf: css "meta[name=csrf]" attr "content"
    #|docs_url: css "a[href^=\"https://\"]" attr "href"
    #|page_title: xpath "normalize-space(//title)"
    #|second_item: xpath "//li[@data-id='2']"
    #|[Asserts]
    #|xpath "count(//li)" == 3
    #|css "#main > ul.items > li.active" == "First"
    #|css "li:nth-child(3)" == "Third"
    #|css "ul.items li" count == 3
    #|xpath "//meta[@name='csrf']/@content" == "tok_98765"
  let doc = @dsl.parse_document(src, file="html.tide")
  let ctx = @engine.EvalContext::new()
  let resp = m2_response(
    200,
    [("Content-Type", "text/html; charset=utf-8")],
    html,
  )
  let ev = @engine.evaluate_entry(doc.entries[0], resp, ctx)
  assert_true(ev.passed)
  assert_eq(ev.captures.get("csrf"), Some(@engine.Value::Str("tok_98765")))
  assert_eq(
    ev.captures.get("docs_url"),
    Some(@engine.Value::Str("https://moontide.dev/docs")),
  )
  assert_eq(
    ev.captures.get("page_title"),
    Some(@engine.Value::Str("Moontide Dashboard")),
  )
  assert_eq(ev.captures.get("second_item"), Some(@engine.Value::Str("Second")))
}

///|
test "FR-011 M2: jsonschema full validation (pass and violation)" {
  let schema =
    #|{
    #|  "$defs": {
    #|    "item": {
    #|      "type": "object",
    #|      "required": ["sku", "qty"],
    #|      "additionalProperties": false,
    #|      "properties": {
    #|        "sku": { "type": "string", "pattern": "^SKU-[0-9]+$" },
    #|        "qty": { "type": "integer", "minimum": 1 }
    #|      }
    #|    }
    #|  },
    #|  "type": "object",
    #|  "required": ["order_id", "email", "items"],
    #|  "properties": {
    #|    "order_id": { "type": "string", "pattern": "^ORD-[0-9]+$" },
    #|    "email": { "type": "string", "format": "email" },
    #|    "items": { "type": "array", "minItems": 1, "items": { "$ref": "#/$defs/item" } }
    #|  }
    #|}
  let src =
    #|POST http://example.com/orders
    #|HTTP 201
    #|[Asserts]
    #|jsonschema "schemas/order.schema.json"
  let doc = @dsl.parse_document(src, file="schema.tide")
  let ctx = @engine.EvalContext::new()
  @engine.preload_json_schema(ctx, "schemas/order.schema.json", schema)
  let ok_body =
    #|{"order_id":"ORD-42","email":"alice@example.com","items":[{"sku":"SKU-100","qty":2}]}
  let ev_ok = @engine.evaluate_entry(
    doc.entries[0],
    m2_response(201, [], ok_body),
    ctx,
  )
  assert_true(ev_ok.passed)
  let bad_body =
    #|{"order_id":"ORD-42","email":"alice@example.com","items":[{"sku":"BAD","qty":0}]}
  let ev_bad = @engine.evaluate_entry(
    doc.entries[0],
    m2_response(201, [], bad_body),
    ctx,
  )
  assert_false(ev_bad.passed)
  assert_true(ev_bad.asserts[0].message is Some(_))
}

///|
test "FR-011 M2: Cookie Jar attributes (Secure/Path/Max-Age deletion) and cookie[Attr] queries" {
  let src =
    #|GET https://app.example.com/login
    #|HTTP 200
    #|[Asserts]
    #|cookie "sid" == "abc123"
    #|cookie "sid[HttpOnly]" == true
    #|cookie "sid[Secure]" == true
    #|cookie "sid[Path]" == "/api"
    #|cookie "sid[Max-Age]" == 3600
    #|
    #|GET http://app.example.com/api/me
    #|HTTP 200
    #|
    #|GET https://app.example.com/api/me
    #|HTTP 200
    #|
    #|GET https://app.example.com/logout
    #|HTTP 200
  let doc = @dsl.parse_document(src, file="cookies.tide")
  let ctx = @engine.EvalContext::new()
  let login_resp = m2_response(
    200,
    [
      (
        "Set-Cookie", "sid=abc123; Path=/api; Max-Age=3600; Secure; HttpOnly; SameSite=Lax",
      ),
      ("Set-Cookie", "theme=dark; Path=/"),
    ],
    "ok",
  )
  let ev1 = @engine.evaluate_entry(doc.entries[0], login_resp, ctx)
  assert_true(ev1.passed)
  // Entry 2 is http:// -> Secure cookie `sid` MUST NOT be sent, `theme` IS sent
  let req_http = @engine.build_http_request(
    doc.entries[1].request,
    ctx,
    m2_hooks(),
  )
  let mut http_cookie = ""
  for h in req_http.headers {
    if h.0 == "Cookie" {
      http_cookie = h.1
    }
  }
  assert_false(http_cookie.contains("sid="))
  assert_true(http_cookie.contains("theme=dark"))
  // Entry 3 is https://.../api/me -> both `sid` and `theme` sent
  let req_https = @engine.build_http_request(
    doc.entries[2].request,
    ctx,
    m2_hooks(),
  )
  let mut https_cookie = ""
  for h in req_https.headers {
    if h.0 == "Cookie" {
      https_cookie = h.1
    }
  }
  assert_true(https_cookie.contains("sid=abc123"))
  assert_true(https_cookie.contains("theme=dark"))
  // Logout deletes `sid` with Max-Age=0
  let logout_resp = m2_response(
    200,
    [("Set-Cookie", "sid=; Path=/api; Max-Age=0")],
    "bye",
  )
  ignore(@engine.evaluate_entry(doc.entries[3], logout_resp, ctx))
  assert_false(ctx.cookies.contains("sid"))
  assert_true(ctx.cookies.contains("theme"))
}

///|
test "FR-011 M2: MultipartFormData file upload, base64/hex bodies, and CSV data-driven rows" {
  let src =
    #|POST http://example.com/upload?user={{csv("users.csv", "email")}}
    #|[MultipartFormData]
    #|role: {{csv("users.csv", "role")}}
    #|avatar: file,logo.png;
    #|HTTP 200
    #|
    #|POST http://example.com/raw1
    #|base64,SGVsbG8=;
    #|HTTP 200
    #|
    #|POST http://example.com/raw2
    #|hex,57 6f 72 6c 64;
    #|HTTP 200
  let doc = @dsl.parse_document(src, file="upload.tide")
  let ctx = @engine.EvalContext::new()
  @engine.preload_csv_data(
    ctx, "users.csv", "email,role\n\"alice@a.com\",admin\n\"bob@b.com\",member\n",
  )
  ctx.vars["__file:logo.png"] = @engine.Value::Bytes(b"\x89PNG\r\n")
  // Row 0
  @engine.set_csv_row(ctx, 0L)
  let req0 = @engine.build_http_request(doc.entries[0].request, ctx, m2_hooks())
  assert_eq(req0.url, "http://example.com/upload?user=alice@a.com")
  let body_str = @utf8.decode_lossy(req0.body)
  assert_true(body_str.contains("name=\"role\"\r\n\r\nadmin"))
  assert_true(body_str.contains("filename=\"logo.png\""))
  assert_true(body_str.contains("Content-Type: image/png"))
  // Row 1 (and wrapping row 2 -> row 0)
  @engine.set_csv_row(ctx, 1L)
  let req1 = @engine.build_http_request(doc.entries[0].request, ctx, m2_hooks())
  assert_eq(req1.url, "http://example.com/upload?user=bob@b.com")
  @engine.set_csv_row(ctx, 2L)
  let req2 = @engine.build_http_request(doc.entries[0].request, ctx, m2_hooks())
  assert_eq(req2.url, "http://example.com/upload?user=alice@a.com")
  // Base64 & Hex bodies
  let req_b64 = @engine.build_http_request(
    doc.entries[1].request,
    ctx,
    m2_hooks(),
  )
  assert_eq(@utf8.decode_lossy(req_b64.body), "Hello")
  let req_hex = @engine.build_http_request(
    doc.entries[2].request,
    ctx,
    m2_hooks(),
  )
  assert_eq(@utf8.decode_lossy(req_hex.body), "World")
}
