///|
test "FR-007 easy: HDR histogram records samples and returns summary" {
  let h = @stats.HdrHistogram::new(max_value_us=60_000_000L, sigfigs=3)
  h.record(1_000L)
  h.record(2_000L)
  h.record(5_000L)
  assert_eq(h.count(), 3L)
  let summary = h.summary()
  assert_eq(summary.count, 3L)
}
