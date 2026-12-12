///|
pub struct ByteRange {
  offset : Int64
  length : Int32
}

///|
pub struct RangePlan {
  channel : Channel
  start : Int32
  count : Int32
  priv requests : Array[ByteRange]
  priv chunks : Array[Segment]
  priv stride : Int32
  priv bytes : Int32
  priv cap : Limits
}

///|
pub fn RangePlan::ranges(self : RangePlan) -> Array[ByteRange] {
  self.requests.copy()
}

///|
fn locate(chunks : Array[Segment], pos : Int64) -> Int32 raise @bin.MdfError {
  let mut lo = 0
  let mut hi = chunks.length()
  while lo < hi {
    let mid = (lo + hi) / 2
    if chunks[mid].logical + chunks[mid].size <= pos {
      lo = mid + 1
    } else {
      hi = mid
    }
  }
  guard lo < chunks.length() && chunks[lo].logical <= pos else {
    raise @bin.Fault(pos, "DT", "unmapped record byte")
  }
  lo
}

///|
priv struct Requests {
  parts : Array[ByteRange]
  compressed : Map[Int64, Bool]
  mut remaining : Int32
}

///|
fn Requests::add(
  self : Requests,
  chunks : Array[Segment],
  start : Int64,
  width : Int32,
) -> Unit raise @bin.MdfError {
  let mut pos = start
  let end = start + width.to_int64()
  while pos < end {
    let chunk = chunks[locate(chunks, pos)]
    let stop = end.min(chunk.logical + chunk.size)
    let size = (stop - pos).to_int()
    if chunk.zip < 0 {
      guard size <= self.remaining else {
        raise @bin.Fault(chunk.offset, "DT", "window budget")
      }
      self.remaining -= size
      self.parts.push({
        offset: chunk.offset + (pos - chunk.logical),
        length: size,
      })
    } else if !self.compressed.contains(chunk.offset) {
      let charge = chunk.size.max(chunk.stored)
      guard charge <= self.remaining.to_int64() else {
        raise @bin.Fault(chunk.offset, "DZ", "window budget")
      }
      self.remaining -= charge.to_int()
      self.compressed[chunk.offset] = true
      self.parts.push({ offset: chunk.offset, length: chunk.stored.to_int(), })
    }
    guard self.parts.length() <= 524288 else {
      raise @bin.Fault(chunk.offset, "DT", "too many intervals")
    }
    pos = stop
  }
}

///|
fn Requests::merge(self : Requests) -> Array[ByteRange] {
  self.parts.sort_by((first, second) => first.offset.compare(second.offset))
  let result : Array[ByteRange] = []
  for item in self.parts {
    let last = result.length() - 1
    if last >= 0 {
      let prev = result[last]
      let delta = item.offset - prev.offset
      if delta <= prev.length.to_int64() &&
        delta + item.length.to_int64() <= 268435456L {
        result[last] = {
          offset: prev.offset,
          length: prev.length.max(delta.to_int() + item.length),
        }
        continue
      }
    }
    result.push(item)
  }
  result
}

///|
pub fn Index::plan(
  self : Index,
  name : String,
  start~ : Int32,
  count~ : Int32,
  occurrence~ : Int32 = 0,
) -> RangePlan raise @bin.MdfError {
  let mut seen = 0
  for data in self.data {
    for group in data.groups {
      for channel in group.channels {
        if channel.name != name {
          continue
        }
        seen += 1
        if seen - 1 != occurrence {
          continue
        }
        guard data.id_size == 0 && channel.kind != 1 else {
          raise @bin.Fault(
            channel.address,
            "CN",
            "window needs sorted fixed records",
          )
        }
        guard start >= 0 &&
          count >= 0 &&
          count <= self.limits.samples &&
          count <= 262144 &&
          start <= group.cycles - count else {
          raise @bin.Fault(channel.address, "CN", "invalid sample window")
        }
        let requests : Requests = {
          parts: [],
          compressed: Map([]),
          remaining: self.limits.output,
        }
        for sample in start..<(start + count) {
          let pos = sample.to_int64() * group.stride.to_int64()
          requests.add(data.chunks, pos + channel.pos.to_int64(), channel.span)
          if channel.invalid is Some(bit) {
            requests.add(
              data.chunks,
              pos + (group.bytes + bit / 8).to_int64(),
              1,
            )
          }
        }
        return {
          channel,
          start,
          count,
          requests: requests.merge(),
          chunks: data.chunks.copy(),
          stride: group.stride,
          bytes: group.bytes,
          cap: self.limits,
        }
      }
    }
  }
  raise @bin.Fault(64L, "HD", "no matching channel")
}

///|
priv struct Window {
  plan : RangePlan
  parts : Array[Bytes]
  expanded : Map[Int64, Bytes]
  room : Budget
}

///|
fn Window::slice(
  self : Window,
  offset : Int64,
  size : Int32,
) -> BytesView raise @bin.MdfError {
  let intervals = self.plan.requests
  let mut lo = 0
  let mut hi = intervals.length()
  while lo < hi {
    let mid = (lo + hi) / 2
    if intervals[mid].offset <= offset {
      lo = mid + 1
    } else {
      hi = mid
    }
  }
  guard lo > 0 else { raise @bin.Fault(offset, "DT", "unavailable range") }
  let delta = offset - intervals[lo - 1].offset
  guard delta <= (intervals[lo - 1].length - size).to_int64() else {
    raise @bin.Fault(offset, "DT", "missing range tail")
  }
  self.parts[lo - 1][delta.to_int():delta.to_int() + size]
}

///|
fn Window::get(
  self : Window,
  start : Int64,
  width : Int32,
) -> @bin.View raise @bin.MdfError {
  let mut pos = start
  let end = start + width.to_int64()
  let out = @buffer.Buffer()
  let mut base = 0L
  while pos < end {
    let chunks = self.plan.chunks
    let chunk = chunks[locate(chunks, pos)]
    let stop = end.min(chunk.logical + chunk.size)
    let delta = pos - chunk.logical
    let size = (stop - pos).to_int()
    if pos == start {
      base = chunk.offset + (if chunk.zip < 0 { delta } else { 0L })
    }
    let part = if chunk.zip < 0 {
      self.slice(chunk.offset + delta, size)
    } else {
      let bytes = match self.expanded.get(chunk.offset) {
        Some(cached) => cached
        None => {
          guard chunk.size <= self.room.bytes.to_int64() else {
            raise @bin.Fault(chunk.offset, "DZ", "probe expansion budget")
          }
          self.room.bytes -= chunk.size.to_int()
          let data = chunk.unpack(
            self.slice(chunk.offset, chunk.stored.to_int()),
          )
          self.expanded[chunk.offset] = data
          data
        }
      }
      bytes[delta.to_int():delta.to_int() + size]
    }
    if size == width {
      return { data: part, base, tag: "CN", }
    }
    out.write_bytesview(part)
    pos = stop
  }
  { data: out.to_bytes()[:], base, tag: "CN", }
}

///|
pub fn RangePlan::decode(
  self : RangePlan,
  parts : Array[Bytes],
) -> Array[Sample] raise @bin.MdfError {
  self.resolve(parts, Map([]), budget(self.cap))
}

///|
fn RangePlan::resolve(
  self : RangePlan,
  parts : Array[Bytes],
  expanded : Map[Int64, Bytes],
  room : Budget,
) -> Array[Sample] raise @bin.MdfError {
  guard parts.length() == self.requests.length() else {
    raise @bin.Fault(self.channel.address, "CN", "range count mismatch")
  }
  for index, part in parts {
    let request = self.requests[index]
    guard part.length() == request.length else {
      raise @bin.Fault(request.offset, "DT", "short range")
    }
  }
  let window : Window = { plan: self, parts, expanded, room, }
  let empty : @bin.View = { data: b"", tag: "SD", base: 0L, }
  Array::makei(self.count, index => {
    let pos = (self.start + index).to_int64() * self.stride.to_int64()
    let field = window.get(pos + self.channel.pos.to_int64(), self.channel.span)
    let invalid = match self.channel.invalid {
      None => false
      Some(bit) =>
        (
          window.get(pos + (self.bytes + bit / 8).to_int64(), 1).num(0, 1) &
          (1 << (bit % 8))
        ) !=
        0
    }
    self.channel.sample(field, empty, invalid, room)
  })
}

///|
pub fn RangePlan::read(
  self : RangePlan,
  read : Reader,
) -> Array[Sample] raise @bin.MdfError {
  self.decode(self.requests.map(item => read(item.offset, item.length)))
}

///|
priv struct TimeAxis {
  meta : Index
  master : Channel
  occurrence : Int32
  cycles : Int32
  read : Reader
  packed : Map[(Int64, Int32), Bytes]
  expanded : Map[Int64, Bytes]
  room : Budget
  mut remaining : Int32
}

///|
fn TimeAxis::lower(
  self : TimeAxis,
  target : Double,
) -> Int32 raise @bin.MdfError {
  let mut lo = 0
  let mut hi = self.cycles
  while lo < hi {
    let mid = lo + (hi - lo) / 2
    let probe = self.meta.plan(
      self.master.name,
      start=mid,
      count=1,
      occurrence=self.occurrence,
    )
    let parts = []
    for request in probe.requests {
      let key = (request.offset, request.length)
      if self.packed.get(key) is Some(bytes) {
        parts.push(bytes)
        continue
      }
      guard request.length <= self.remaining else {
        raise @bin.Fault(request.offset, "DT", "time probe budget")
      }
      self.remaining -= request.length
      let bytes = (self.read)(request.offset, request.length)
      self.packed[key] = bytes
      parts.push(bytes)
    }
    let sample = probe.resolve(parts, self.expanded, self.room)[0]
    let stamp = match sample.physical {
      Real(value) => value
      Signed(value) => value.to_double()
      Unsigned(value) => value.to_double()
      _ => raise @bin.Fault(self.master.address, "CN", "non-numeric time")
    }
    guard !sample.invalid && stamp.is_finite() else {
      raise @bin.Fault(self.master.address, "CN", "invalid time sample")
    }
    if stamp < target {
      lo = mid + 1
    } else {
      hi = mid
    }
  }
  lo
}

///|
pub fn Index::time_plan(
  self : Index,
  name : String,
  from~ : Double,
  until~ : Double,
  read : Reader,
  occurrence~ : Int32 = 0,
) -> RangePlan raise @bin.MdfError {
  guard from.is_finite() && until.is_finite() && from <= until else {
    raise @bin.Fault(64L, "HD", "invalid time window")
  }
  let selected = self.plan(name, start=0, count=0, occurrence~).channel
  let occurrences = Map([])
  for data in self.data {
    for group in data.groups {
      let mut master = None
      let mut matched = false
      for channel in group.channels {
        let prior = occurrences.get(channel.name).unwrap_or(0)
        if channel.kind == 2 && channel.sync == 1 {
          master = Some((channel, prior))
        }
        if channel.address == selected.address {
          matched = true
        }
        occurrences[channel.name] = prior + 1
      }
      if !matched {
        continue
      }
      guard master is Some((clock, prior)) else {
        raise @bin.Fault(group.address, "CG", "time master required")
      }
      let axis : TimeAxis = {
        meta: self,
        master: clock,
        occurrence: prior,
        cycles: group.cycles,
        read,
        packed: Map([]),
        expanded: Map([]),
        room: budget(self.limits),
        remaining: self.limits.output,
      }
      let start = axis.lower(from)
      let stop = axis.lower(until)
      return self.plan(name, start~, count=stop - start, occurrence~)
    }
  }
  raise @bin.Fault(selected.address, "CN", "no time master")
}
