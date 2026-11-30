///|
test "FR-001 difficult: syntax error preserves line and column span" {
  let src =
    #|GET https://api.example.com/ping
    #|[UnknownSection]
    #|foo: bar
  try @dsl.parse_document(src, file="bad.tide") catch {
    @dsl.ParseError::InvalidSection(name~, span~) => {
      assert_eq(name, "UnknownSection")
      assert_eq(span.line, 2)
    }
    _ => fail("expected InvalidSection")
  } noraise {
    _ => fail("expected parse error")
  }
}

///|
test "FR-004 difficult: formatter is idempotent across re-parse" {
  let src =
    #|GET {{base_url}}/items
    #|HTTP 200
  let doc = @dsl.parse_document(src, file="fmt.tide")
  let formatted1 = @dsl.format_document(doc)
  let reparsed = @dsl.parse_document(formatted1, file="fmt.tide")
  let formatted2 = @dsl.format_document(reparsed)
  assert_eq(formatted1, formatted2)
}

///|
test "FR-001/SEC-002 difficult: query, form, basic auth, count filter, and path traversal check" {
  let src =
    #|POST {{base_url}}/search
    #|[QueryStringParams]
    #|q: moonbit
    #|[BasicAuth]
    #|alice: secret
    #|[FormParams]
    #|page: 1
    #|HTTP 2xx
    #|[Asserts]
    #|jsonpath "$.items" count == 3
    #|jsonpath "$.items[0].name" startsWith "moon"
  let doc = @dsl.parse_document(src, file="search.tide")
  assert_eq(doc.entries.length(), 1)
  assert_eq(doc.entries[0].request.query_params.length(), 1)
  assert_eq(doc.entries[0].request.headers.length(), 1)
  let diags = @dsl.check_document(doc, provided_vars=["base_url"])
  assert_eq(diags.length(), 0)
  // SEC-002 path traversal check
  let bad_file_src =
    #|POST http://localhost/upload
    #|file,../secret.txt;
    #|HTTP 200
  let bad_doc = @dsl.parse_document(bad_file_src, file="sec.tide")
  let sec_diags = @dsl.check_document(bad_doc, provided_vars=[])
  assert_true(sec_diags.length() > 0)
  assert_eq(sec_diags[0].code, "SEC002")
}
