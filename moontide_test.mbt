///|
test "ADR-005: exit code contract maps cleanly to 0, 1, 2, 3" {
  assert_eq(@moontide.ExitCode::Ok.code(), 0)
  assert_eq(@moontide.ExitCode::CliOrSyntaxError.code(), 1)
  assert_eq(@moontide.ExitCode::RuntimeOrAssertError.code(), 2)
  assert_eq(@moontide.ExitCode::ThresholdBreached.code(), 3)
  assert_eq(@moontide.version, "0.1.0")
}
