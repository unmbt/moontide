///|
let ipc_magic : Bytes = b"MTDF"

///|
let ipc_version : Byte = b'\x01'

///|
priv struct ByteReader {
  bytes : Bytes
  mut pos : Int32
}

///|
fn ByteReader::ensure(self : ByteReader, n : Int32) -> Unit raise StatsError {
  if n < 0 || self.pos + n > self.bytes.length() {
    raise StatsError::InvalidIpcFrame(
      detail="unexpected end of IPC delta frame at offset \{self.pos}",
    )
  }
}

///|
fn ByteReader::read_byte(self : ByteReader) -> Byte raise StatsError {
  self.ensure(1)
  let b = self.bytes[self.pos]
  self.pos = self.pos + 1
  b
}

///|
fn ByteReader::read_i32_le(self : ByteReader) -> Int32 raise StatsError {
  self.ensure(4)
  let b0 = self.bytes[self.pos].to_int()
  let b1 = self.bytes[self.pos + 1].to_int()
  let b2 = self.bytes[self.pos + 2].to_int()
  let b3 = self.bytes[self.pos + 3].to_int()
  self.pos = self.pos + 4
  b0 | (b1 << 8) | (b2 << 16) | (b3 << 24)
}

///|
fn ByteReader::read_i64_le(self : ByteReader) -> Int64 raise StatsError {
  self.ensure(8)
  let mut acc = 0L
  for i in 0..<8 {
    let b = self.bytes[self.pos + i].to_int64() & 0xFFL
    acc = acc | (b << (i * 8))
  }
  self.pos = self.pos + 8
  acc
}

///|
fn ByteReader::read_bytes(
  self : ByteReader,
  len : Int32,
) -> Bytes raise StatsError {
  self.ensure(len)
  let slice = self.bytes[self.pos:self.pos + len].to_owned()
  self.pos = self.pos + len
  slice
}

///|
/// Encode a `WorkerDeltaFrame` for pipe transport between Worker and Master.
pub fn encode_delta_frame(frame : WorkerDeltaFrame) -> Bytes {
  let buf = @buffer.Buffer(capacity=128)
  buf.write_bytesview(ipc_magic)
  buf.write_byte(ipc_version)
  buf.write_int_le(frame.worker_id)
  buf.write_int64_le(frame.seq)
  buf.write_int64_le(frame.delta_requests)
  buf.write_int64_le(frame.delta_errors)
  buf.write_int64_le(frame.delta_bytes)
  buf.write_int_le(frame.status_deltas.length())
  frame.status_deltas.each((code, count) => {
    buf.write_int_le(code)
    buf.write_int64_le(count)
  })
  buf.write_int_le(frame.error_deltas.length())
  frame.error_deltas.each((key, count) => {
    let key_bytes = @utf8.encode(key)
    buf.write_int_le(key_bytes.length())
    buf.write_bytesview(key_bytes)
    buf.write_int64_le(count)
  })
  buf.write_int_le(frame.histogram_payload.length())
  buf.write_bytesview(frame.histogram_payload)
  buf.to_bytes()
}

///|
/// Decode a `WorkerDeltaFrame` received by the Master process.
pub fn decode_delta_frame(bytes : Bytes) -> WorkerDeltaFrame raise StatsError {
  let r : ByteReader = { bytes, pos: 0, }
  let magic = r.read_bytes(4)
  if magic != ipc_magic {
    raise StatsError::InvalidIpcFrame(detail="invalid IPC frame magic header")
  }
  let ver = r.read_byte()
  if ver != ipc_version {
    raise StatsError::InvalidIpcFrame(
      detail="unsupported IPC frame version \{ver.to_int()}",
    )
  }
  let worker_id = r.read_i32_le()
  let seq = r.read_i64_le()
  let delta_requests = r.read_i64_le()
  let delta_errors = r.read_i64_le()
  let delta_bytes = r.read_i64_le()
  let status_len = r.read_i32_le()
  if status_len < 0 {
    raise StatsError::InvalidIpcFrame(detail="negative status_deltas length")
  }
  let status_deltas : Map[Int32, Int64] = Map([])
  for _ in 0..<status_len {
    let code = r.read_i32_le()
    let count = r.read_i64_le()
    status_deltas[code] = count
  }
  let err_len = r.read_i32_le()
  if err_len < 0 {
    raise StatsError::InvalidIpcFrame(detail="negative error_deltas length")
  }
  let error_deltas : Map[String, Int64] = Map([])
  for _ in 0..<err_len {
    let key_len = r.read_i32_le()
    let key_bytes = r.read_bytes(key_len)
    let key = @utf8.decode(key_bytes) catch {
      _ =>
        raise StatsError::InvalidIpcFrame(
          detail="invalid UTF-8 in error_deltas key",
        )
    }
    let count = r.read_i64_le()
    error_deltas[key] = count
  }
  let hist_len = r.read_i32_le()
  let histogram_payload = r.read_bytes(hist_len)
  if r.pos != bytes.length() {
    raise StatsError::InvalidIpcFrame(
      detail="trailing bytes in IPC frame: \{bytes.length() - r.pos}",
    )
  }
  {
    worker_id,
    seq,
    delta_requests,
    delta_errors,
    delta_bytes,
    status_deltas,
    error_deltas,
    histogram_payload,
  }
}
