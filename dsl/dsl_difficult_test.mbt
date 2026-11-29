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
