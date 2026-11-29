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
