///|
test "FR-011 M2: parses MultipartFormData, base64, hex, css attr, regex literals, and predicates" {
  let src =
    #|POST {{base_url}}/upload
    #|[MultipartFormData]
    #|field1: hello
    #|avatar: file,assets/logo.png; image/png
    #|HTTP 200
    #|[Captures]
    #|csrf: css "meta[name=csrf]" attr "content"
    #|ver: regex /v([0-9]+\.[0-9]+)/
    #|title: xpath "string(//title)"
    #|[Asserts]
    #|jsonpath "$.tags" not isEmpty
    #|jsonpath "$.active" isBoolean
    #|jsonpath "$.meta" isObject
    #|body matches /^v[0-9]+/
    #|
    #|POST {{base_url}}/bin
    #|base64,SGVsbG8=;
    #|HTTP 200
    #|
    #|POST {{base_url}}/hexbin
    #|hex,48656c6c6f;
    #|HTTP 200
  let doc = @dsl.parse_document(src, file="m2.tide")
  assert_eq(doc.entries.length(), 3)
  match doc.entries[0].request.body {
    Multipart(kvs) => {
      assert_eq(kvs.length(), 2)
      assert_eq(kvs[0].key, "field1")
      assert_eq(kvs[1].key, "avatar")
    }
    _ => fail("expected Multipart body")
  }
  match doc.entries[1].request.body {
    Base64(b) => assert_eq(b, "SGVsbG8=")
    _ => fail("expected Base64 body")
  }
  match doc.entries[2].request.body {
    Hex(h) => assert_eq(h, "48656c6c6f")
    _ => fail("expected Hex body")
  }
  let diags = @dsl.check_document(doc, provided_vars=["base_url"])
  assert_eq(diags.length(), 0)
  // Idempotent formatting
  let fmt1 = @dsl.format_document(doc)
  assert_true(fmt1.contains("[MultipartFormData]"))
  assert_true(fmt1.contains("css \"meta[name=csrf]\" attr \"content\""))
  assert_true(fmt1.contains("base64,SGVsbG8=;"))
  assert_true(fmt1.contains("hex,48656c6c6f;"))
  let reparsed = @dsl.parse_document(fmt1, file="m2.tide")
  let fmt2 = @dsl.format_document(reparsed)
  assert_eq(fmt1, fmt2)
}

///|
test "FR-011/SEC-002 M2: static check catches path traversal in csv() and multipart file refs" {
  let src =
    #|POST http://localhost/users
    #|[MultipartFormData]
    #|secret: file,../../etc/passwd;
    #|HTTP 200
    #|
    #|GET http://localhost/u/{{csv("../outside.csv", "id")}}
    #|HTTP 200
  let doc = @dsl.parse_document(src, file="bad_sec.tide")
  let diags = @dsl.check_document(doc, provided_vars=[])
  assert_eq(diags.length(), 2)
  assert_eq(diags[0].code, "SEC002")
  assert_eq(diags[1].code, "SEC002")
  assert_eq(@dsl.extract_csv_paths(doc), ["../outside.csv"])
  assert_eq(@dsl.extract_file_ref_paths(doc), ["../../etc/passwd"])
}
