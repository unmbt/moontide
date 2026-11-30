///|
/// Opaque O(1)-memory High Dynamic Range Histogram (values in microseconds).
pub struct HdrHistogram {
  priv max_value_us : Int64
  priv sigfigs : Int32
  priv sub_bucket_half_count_magnitude : Int32
  priv sub_bucket_half_count : Int32
  priv sub_bucket_count : Int32
  priv sub_bucket_mask : Int64
  priv bucket_count : Int32
  priv counts : FixedArray[Int64]
  priv mut total_count : Int64
  priv mut min_value : Int64
  priv mut max_value : Int64
  priv mut sum_value : Double
}

///|
fn pow10_int64(exp : Int32) -> Int64 {
  let mut acc = 1L
  for _ in 0..<exp {
    acc = acc * 10L
  }
  acc
}

///|
/// Create a new HDR Histogram (default `max_value_us = 60_000_000L`, `sigfigs = 3`).
pub fn HdrHistogram::new(
  max_value_us~ : Int64 = 60_000_000L,
  sigfigs~ : Int32 = 3,
) -> HdrHistogram raise StatsError {
  if sigfigs < 1 || sigfigs > 5 {
    raise StatsError::InvalidConfig(
      detail="sigfigs must be between 1 and 5, got \{sigfigs}",
    )
  }
  if max_value_us < 2L {
    raise StatsError::InvalidConfig(
      detail="max_value_us must be >= 2, got \{max_value_us}",
    )
  }
  let largest_single = 2L * pow10_int64(sigfigs)
  let mut sub_bucket_count_magnitude : Int32 = 1
  while 1L << sub_bucket_count_magnitude < largest_single {
    sub_bucket_count_magnitude = sub_bucket_count_magnitude + 1
  }
  let sub_bucket_half_count_magnitude = sub_bucket_count_magnitude - 1
  let sub_bucket_count = 1 << sub_bucket_count_magnitude
  let sub_bucket_half_count = sub_bucket_count >> 1
  let sub_bucket_mask = sub_bucket_count.to_int64() - 1L
  let mut smallest_untrackable = sub_bucket_count.to_int64()
  let mut bucket_count : Int32 = 1
  while smallest_untrackable <= max_value_us {
    if smallest_untrackable > 1L << 61 {
      bucket_count = bucket_count + 1
      break
    }
    smallest_untrackable = smallest_untrackable << 1
    bucket_count = bucket_count + 1
  }
  let counts_len = (bucket_count + 1) * sub_bucket_half_count
  let counts = FixedArray::make(counts_len, 0L)
  {
    max_value_us,
    sigfigs,
    sub_bucket_half_count_magnitude,
    sub_bucket_half_count,
    sub_bucket_count,
    sub_bucket_mask,
    bucket_count,
    counts,
    total_count: 0L,
    min_value: 0L,
    max_value: 0L,
    sum_value: 0.0,
  }
}

///|
fn HdrHistogram::counts_index(self : HdrHistogram, value_us : Int64) -> Int32 {
  let val_or_mask = value_us | self.sub_bucket_mask
  let lz = val_or_mask.clz()
  let bucket_index = 64 - self.sub_bucket_half_count_magnitude - 1 - lz
  let sub_bucket_index = (value_us >> bucket_index).to_int()
  (bucket_index << self.sub_bucket_half_count_magnitude) + sub_bucket_index
}

///|
fn HdrHistogram::value_from_index(
  self : HdrHistogram,
  bucket_index : Int32,
  sub_bucket_index : Int32,
) -> Int64 {
  let high = ((sub_bucket_index.to_int64() + 1L) << bucket_index) - 1L
  if self.total_count > 0L && high > self.max_value {
    self.max_value
  } else {
    high
  }
}

///|
/// Record a single latency observation in microseconds.
pub fn HdrHistogram::record(
  self : HdrHistogram,
  value_us : Int64,
) -> Unit raise StatsError {
  if value_us < 0L || value_us > self.max_value_us {
    raise StatsError::OutOfRange(value_us~, max_us=self.max_value_us)
  }
  let idx = self.counts_index(value_us)
  self.counts[idx] = self.counts[idx] + 1L
  if self.total_count == 0L {
    self.min_value = value_us
    self.max_value = value_us
  } else {
    if value_us < self.min_value {
      self.min_value = value_us
    }
    if value_us > self.max_value {
      self.max_value = value_us
    }
  }
  self.total_count = self.total_count + 1L
  self.sum_value = self.sum_value + value_us.to_double()
}

///|
/// Losslessly merge another histogram with identical bucket geometry into `self`.
pub fn HdrHistogram::merge(
  self : HdrHistogram,
  other : HdrHistogram,
) -> Unit raise StatsError {
  if self.max_value_us != other.max_value_us || self.sigfigs != other.sigfigs {
    raise StatsError::IncompatibleHistograms(
      detail="cannot merge histograms with different geometry (max=\{self.max_value_us}/\{other.max_value_us}, sigfigs=\{self.sigfigs}/\{other.sigfigs})",
    )
  }
  if other.total_count == 0L {
    return
  }
  for i in 0..<self.counts.length() {
    self.counts[i] = self.counts[i] + other.counts[i]
  }
  if self.total_count == 0L {
    self.min_value = other.min_value
    self.max_value = other.max_value
  } else {
    if other.min_value < self.min_value {
      self.min_value = other.min_value
    }
    if other.max_value > self.max_value {
      self.max_value = other.max_value
    }
  }
  self.total_count = self.total_count + other.total_count
  self.sum_value = self.sum_value + other.sum_value
}

///|
/// Total number of recorded samples.
pub fn HdrHistogram::count(self : HdrHistogram) -> Int64 {
  self.total_count
}

///|
/// Query percentile latency in microseconds (`quantile` in `0.0..=100.0`).
pub fn HdrHistogram::percentile(
  self : HdrHistogram,
  quantile : Double,
) -> Int64 {
  if self.total_count == 0L {
    return 0L
  }
  let q = if quantile < 0.0 {
    0.0
  } else if quantile > 100.0 {
    100.0
  } else {
    quantile
  }
  if q == 0.0 {
    return self.min_value
  }
  if q >= 100.0 {
    return self.max_value
  }
  let target_f = @math.ceil(q / 100.0 * self.total_count.to_double())
  let target = if target_f < 1.0 { 1L } else { target_f.to_int64() }
  let mut cumulative = 0L
  // Bucket 0 covers 0 .. sub_bucket_count - 1
  for sub in 0..<self.sub_bucket_count {
    let c = self.counts[sub]
    if c > 0L {
      cumulative = cumulative + c
      if cumulative >= target {
        return self.value_from_index(0, sub)
      }
    }
  }
  // Buckets 1 .. bucket_count - 1 cover sub_bucket_half_count .. sub_bucket_count - 1
  for b in 1..<self.bucket_count {
    let base = b << self.sub_bucket_half_count_magnitude
    for sub in self.sub_bucket_half_count..<self.sub_bucket_count {
      let c = self.counts[base + sub]
      if c > 0L {
        cumulative = cumulative + c
        if cumulative >= target {
          return self.value_from_index(b, sub)
        }
      }
    }
  }
  self.max_value
}

///|
/// Compute the standard percentile latency summary snapshot.
pub fn HdrHistogram::summary(self : HdrHistogram) -> LatencySummary {
  if self.total_count == 0L {
    return {
      count: 0L,
      min_us: 0L,
      mean_us: 0.0,
      p50_us: 0L,
      p75_us: 0L,
      p90_us: 0L,
      p95_us: 0L,
      p99_us: 0L,
      p999_us: 0L,
      max_us: 0L,
    }
  }
  {
    count: self.total_count,
    min_us: self.min_value,
    mean_us: self.sum_value / self.total_count.to_double(),
    p50_us: self.percentile(50.0),
    p75_us: self.percentile(75.0),
    p90_us: self.percentile(90.0),
    p95_us: self.percentile(95.0),
    p99_us: self.percentile(99.0),
    p999_us: self.percentile(99.9),
    max_us: self.max_value,
  }
}

///|
/// Fixed bucket array length (O(1) memory upper bound, independent of sample count).
pub fn HdrHistogram::bucket_array_len(self : HdrHistogram) -> Int32 {
  self.counts.length()
}

///|
/// Aggregate HDR Histogram buckets into `num_bins` evenly spaced `(upper_bound_us, count)` bins
/// spanning `[min_value, max_value]` in O(1) memory (for live TUI and terminal histograms).
pub fn HdrHistogram::distribution_buckets(
  self : HdrHistogram,
  num_bins~ : Int32 = 10,
) -> Array[(Int64, Int64)] {
  if self.total_count == 0L || num_bins <= 0 {
    return []
  }
  let bins = if num_bins < 2 { 2 } else { num_bins }
  let min_v = self.min_value
  let max_v = self.max_value
  if max_v <= min_v {
    return [(max_v, self.total_count)]
  }
  let bin_counts = FixedArray::make(bins, 0L)
  let span = (max_v - min_v).to_double()
  let bins_d = bins.to_double()
  fn place(val_us : Int64, cnt : Int64) {
    if cnt <= 0L {
      return
    }
    let ratio = (val_us - min_v).to_double() / span
    let raw_idx = (ratio * bins_d).to_int()
    let idx = if raw_idx < 0 {
      0
    } else if raw_idx >= bins {
      bins - 1
    } else {
      raw_idx
    }
    bin_counts[idx] = bin_counts[idx] + cnt
  }
  for sub in 0..<self.sub_bucket_count {
    let c = self.counts[sub]
    if c > 0L {
      place(self.value_from_index(0, sub), c)
    }
  }
  for b in 1..<self.bucket_count {
    let base = b << self.sub_bucket_half_count_magnitude
    for sub in self.sub_bucket_half_count..<self.sub_bucket_count {
      let c = self.counts[base + sub]
      if c > 0L {
        place(self.value_from_index(b, sub), c)
      }
    }
  }
  let out : Array[(Int64, Int64)] = []
  let step = span / bins_d
  for i in 0..<bins {
    let upper = min_v + (step * (i + 1).to_double()).to_int64()
    out.push((if upper > max_v { max_v } else { upper }, bin_counts[i]))
  }
  out
}
