///|
test "NFR-006 mid: merging split HDR histograms matches combined histogram" {
  let h1 = @stats.HdrHistogram::new()
  let h2 = @stats.HdrHistogram::new()
  let combined = @stats.HdrHistogram::new()
  for i in 1..<=100 {
    let sample = i.to_int64() * 1000L
    combined.record(sample)
    if i % 2 == 0 {
      h1.record(sample)
    } else {
      h2.record(sample)
    }
  }
  h1.merge(h2)
  assert_eq(h1.count(), combined.count())
  assert_eq(h1.percentile(99.0), combined.percentile(99.0))
}

///|
test "FR-009 mid: evaluate_thresholds flags p99 breach for exit code 3" {
  let span : @dsl.SourceSpan = {
    file: "checkout.tide",
    line: 30,
    column: 3,
    offset: 0,
    length: 10,
  }
  let summary : @stats.BenchSummary = {
    elapsed_ms: 10_000L,
    total_requests: 1_000L,
    total_errors: 0L,
    total_bytes_received: 512_000L,
    rps: 100.0,
    throughput_bytes_per_sec: 51_200.0,
    status_codes: { 200: 1_000L },
    error_counts: {},
    latency: {
      count: 1_000L,
      min_us: 1_000L,
      mean_us: 40_000.0,
      p50_us: 30_000L,
      p75_us: 60_000L,
      p90_us: 120_000L,
      p95_us: 200_000L,
      p99_us: 310_000L,
      p999_us: 450_000L,
      max_us: 500_000L,
    },
    steps: [],
  }
  let rules : Array[@dsl.ThresholdRule] = [
    { metric: "p99", op: @dsl.ThresholdOp::Lt, value: 250.0, unit: "ms", span, },
  ]
  let results = @stats.evaluate_thresholds(summary, rules)
  assert_eq(results.length(), 1)
  assert_eq(results[0].passed, false)
}
