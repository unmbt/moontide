///|
test "FR-013 difficult: WorkerDeltaFrame round-trips cleanly across IPC codec" {
  let frame : @stats.WorkerDeltaFrame = {
    worker_id: 2,
    seq: 17L,
    delta_requests: 4_500L,
    delta_errors: 3L,
    delta_bytes: 1_048_576L,
    status_deltas: { 200: 4_497L, 503: 3L },
    error_deltas: { "status_mismatch": 3L },
    histogram_payload: b"\x01\x02\x03\x04",
  }
  let encoded = @stats.encode_delta_frame(frame)
  let decoded = @stats.decode_delta_frame(encoded)
  assert_eq(decoded, frame)
}

///|
test "NFR-003/NFR-006 difficult: HDR histogram O(1) memory and <= 0.1% relative precision" {
  let h = @stats.HdrHistogram::new(max_value_us=60_000_000L, sigfigs=3)
  let initial_len = h.bucket_array_len()
  for i in 1..<=10_000 {
    h.record(i.to_int64() * 100L)
  }
  assert_eq(h.bucket_array_len(), initial_len)
  assert_eq(h.count(), 10_000L)
  let p99 = h.percentile(99.0)
  // True p99 of 100..1_000_000 step 100 is 990_000; 0.1% tolerance is +/- 990us
  assert_true(p99 >= 989_000L && p99 <= 991_500L)
  // Invalid IPC frame raises StatsError::InvalidIpcFrame
  try @stats.decode_delta_frame(b"BAD!") catch {
    @stats.StatsError::InvalidIpcFrame(..) => ()
    _ => fail("expected InvalidIpcFrame")
  } noraise {
    _ => fail("expected error on bad IPC frame")
  }
}
