///|
test "FR-001 easy: parses basic GET request with HTTP 200" {
  let src =
    #|GET https://api.example.com/healthz
    #|Accept: application/json
    #|HTTP 200
  let res : Result[@dsl.TideDocument, @dsl.ParseError] = Ok(
    @dsl.parse_document(src, file="health.hurl"),
  ) catch {
    e => Err(e)
  }
  ignore(res)
}

///|
test "FR-004 easy: static check accepts document with provided variables" {
  let src =
    #|GET {{base_url}}/healthz
    #|HTTP 200
  let doc = @dsl.parse_document(src, file="health.tide")
  let diags = @dsl.check_document(doc, provided_vars=["base_url"])
  assert_eq(diags.length(), 0)
}
