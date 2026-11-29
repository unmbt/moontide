///|
fn fixed_hooks() -> @engine.DynamicHooks {
  { now_ms: () => 1_700_000_000_000L, next_u64: () => 42UL, }
}

///|
test "FR-002 easy: renders simple variable interpolation" {
  let ctx = @engine.EvalContext::new()
  ctx.vars["base_url"] = @engine.Value::Str("https://api.example.com")
  let rendered = @engine.render_template(
    "{{base_url}}/v1/ping",
    ctx,
    fixed_hooks(),
  )
  assert_eq(rendered, "https://api.example.com/v1/ping")
}

///|
test "FR-002 easy: renders timestamp dynamic function deterministically" {
  let ctx = @engine.EvalContext::new()
  let rendered = @engine.render_template(
    "ts={{timestamp()}}",
    ctx,
    fixed_hooks(),
  )
  assert_eq(rendered, "ts=1700000000000")
}
