///|
pub struct Sample {
  raw : @cc.Value
  physical : @cc.Value
  invalid : Bool
}

///|
pub struct Series {
  channel : Channel
  samples : Array[Sample]
}

///|
priv struct Budget {
  mut bytes : Int32
  mut values : Int32
  mut content : Int32
}

///|
fn budget(cap : Limits) -> Budget {
  { bytes: cap.output, values: cap.samples, content: cap.output, }
}

///|
fn Segment::unpack(
  self : Segment,
  packed : BytesView,
) -> Bytes raise @bin.MdfError {
  guard packed.length().to_int64() == self.stored else {
    raise @bin.Fault(self.offset, "DZ", "short payload")
  }
  let bytes = @compress.inflate(
    packed,
    self.size.to_int(),
    limit=self.size.to_int(),
    base=self.offset,
  )
  if self.zip == 1 {
    @compress.transpose(bytes, self.columns, undo=true, base=self.offset)
  } else {
    bytes
  }
}

///|
fn load(
  chunks : Array[Segment],
  read : Reader,
  room : Budget,
) -> Bytes raise @bin.MdfError {
  let data = @buffer.Buffer()
  for chunk in chunks {
    guard chunk.size <= room.bytes.to_int64() && chunk.stored <= 268435456L else {
      raise @bin.Fault(chunk.offset, "DT", "aggregate payload budget")
    }
    room.bytes -= chunk.size.to_int()
    let bytes = read(chunk.offset, chunk.stored.to_int())
    guard bytes.length().to_int64() == chunk.stored else {
      raise @bin.Fault(chunk.offset, "DT", "short payload")
    }
    if chunk.zip < 0 {
      data.write_bytesview(bytes)
    } else {
      data.write_bytesview(chunk.unpack(bytes))
    }
  }
  data.to_bytes()
}

///|
fn Channel::value(
  self : Channel,
  field : @bin.View,
  signal : @bin.View,
  room : Budget,
) -> @cc.Value raise @bin.MdfError {
  if self.dtype < 6 {
    let word = field.field(0, self.bit, self.width, big=self.dtype % 2 == 1)
    if self.dtype < 2 {
      return Unsigned(word)
    }
    if self.dtype < 4 {
      let shift = 64 - self.width
      return Signed((word << shift).reinterpret_as_int64() >> shift)
    }
    if self.width == 32 {
      return Real(Float::reinterpret_from_uint(word.to_uint()).to_double())
    }
    return Real(word.reinterpret_as_double())
  }
  let (bytes, at) = if self.kind == 1 {
    let offset = field.num(0, self.span, max=signal.data.length())
    let size = signal.num(offset, 4, max=room.content)
    (signal.take(offset + 4, size), signal.base + offset.to_int64())
  } else {
    (field.data, field.base)
  }
  guard bytes.length() <= room.content else {
    raise @bin.Fault(at, "CN", "variable sample budget")
  }
  room.content -= bytes.length()
  if self.dtype == 10 {
    Blob(bytes.to_owned())
  } else {
    Text(@bin.text(bytes, self.dtype, at))
  }
}

///|
fn Channel::sample(
  self : Channel,
  field : @bin.View,
  signal : @bin.View,
  invalid : Bool,
  room : Budget,
) -> Sample raise @bin.MdfError {
  guard room.values > 0 else {
    raise @bin.Fault(self.address, "CN", "sample budget")
  }
  room.values -= 1
  let raw = self.value(field, signal, room)
  let physical = self.rule.apply(raw)
  if physical is Text(text) && self.rule.kind != 0 {
    guard text.length() <= room.content else {
      raise @bin.Fault(self.address, "CC", "converted text budget")
    }
    room.content -= text.length()
  }
  { raw, physical, invalid: invalid || self.all_invalid, }
}

///|
priv struct Column {
  series : Series
  signal : @bin.View
}

///|
priv struct Records {
  group : Group
  columns : Array[Column]
  mut count : Int32
}

///|
fn DataGroup::decode(
  self : DataGroup,
  read : Reader,
  room : Budget,
  result : Array[Series],
) -> Unit raise @bin.MdfError {
  let table : Map[UInt64, Records] = Map([])
  for group in self.groups {
    guard group.cycles <= room.values / group.channels.length().max(1) else {
      raise @bin.Fault(group.address, "CG", "sample budget")
    }
    let columns : Array[Column] = []
    for channel in group.channels {
      let series : Series = { channel, samples: [], }
      let data = load(channel.signal, read, room)
      let base = if channel.signal.get(0) is Some(chunk) {
        chunk.offset
      } else {
        channel.address
      }
      columns.push({ series, signal: { data: data[:], base, tag: "SD", }, })
      result.push(series)
    }
    table[if self.id_size == 0 { 0UL } else { group.id }] = {
      group,
      columns,
      count: 0,
    }
  }
  let bytes = load(self.chunks, read, room)
  let base = if self.chunks.get(0) is Some(chunk) {
    chunk.offset
  } else {
    self.address
  }
  let data : @bin.View = { data: bytes[:], base, tag: "DT", }
  let mut offset = 0
  while offset < bytes.length() {
    let id = if self.id_size == 0 {
      0UL
    } else {
      data.word(offset, self.id_size)
    }
    guard table.get(id) is Some(row) && row.count < row.group.cycles else {
      raise @bin.Fault(
        base + offset.to_int64(),
        "DT",
        "unknown or excess record ID",
      )
    }
    offset += self.id_size
    let record = data.take(offset, row.group.stride)
    for column in row.columns {
      let channel = column.series.channel
      let invalid = match channel.invalid {
        None => false
        Some(bit) =>
          (record[row.group.bytes + bit / 8].to_int() & (1 << (bit % 8))) != 0
      }
      let field : @bin.View = {
        data: record[channel.pos:channel.pos + channel.span],
        base: base + (offset + channel.pos).to_int64(),
        tag: "CN",
      }
      column.series.samples.push(
        channel.sample(field, column.signal, invalid, room),
      )
    }
    offset += row.group.stride
    row.count += 1
  }
  for _, row in table {
    guard row.count == row.group.cycles else {
      raise @bin.Fault(row.group.address, "CG", "missing records")
    }
  }
}

///|
pub fn Index::decode(
  self : Index,
  read : Reader,
) -> Array[Series] raise @bin.MdfError {
  let result = []
  let room = budget(self.limits)
  for group in self.data {
    group.decode(read, room, result)
  }
  result
}

///|
pub fn parse(
  bytes : Bytes,
  cap~ : Limits = limits(),
) -> Array[Series] raise @bin.MdfError {
  let read = memory(bytes)
  index(bytes.length().to_int64(), read, cap~).decode(read)
}
