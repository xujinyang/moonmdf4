///|
pub(all) enum Storage {
  Plain
  Zlib
  Transposed
}

///|
pub(all) enum Scale {
  Identity
  Linear(Double, Double)
  Table(Array[Double], Bool)
}

///|
pub(all) struct Column {
  name : String
  unit : String
  dtype : Int32
  width : Int32
  scale : Scale
  values : Array[@cc.Value]
}

///|
pub(all) struct Group {
  name : String
  timestamps : Array[Double]
  columns : Array[Column]
}

///|
priv struct Builder {
  out : @buffer.Buffer
}

///|
fn block(
  out : @buffer.Buffer,
  tag : String,
  links : Array[Int32],
  body : Bytes,
) -> Unit {
  out.write_string_utf8("##" + tag)
  out.write_int_le(0)
  out.write_int64_le((24 + links.length() * 8 + body.length()).to_int64())
  out.write_int64_le(links.length().to_int64())
  for link in links {
    out.write_int64_le(link.to_int64())
  }
  out.write_bytesview(body)
  while out.length() % 8 != 0 {
    out.write_byte(0)
  }
}

///|
fn Builder::add(
  self : Builder,
  tag : String,
  links : Array[Int32],
  body : Bytes,
) -> Int32 {
  let at = 168 + self.out.length()
  block(self.out, tag, links, body)
  at
}

///|
fn Builder::text(
  self : Builder,
  value : String,
  xml~ : Bool = false,
) -> Int32 raise @bin.MdfError {
  if value == "" {
    return 0
  }
  guard value.length() <= 65535 && !value.contains("\u0000") else {
    raise @bin.Fault(0L, "TX", "invalid text")
  }
  let bytes = @utf8.encode(value)
  self.add(
    if xml {
      "MD"
    } else {
      "TX"
    },
    [],
    bytes + Bytes::make(8 - bytes.length() % 8, 0),
  )
}

///|
fn Builder::scale(
  self : Builder,
  scale : Scale,
  unit : Int32,
) -> Int32 raise @bin.MdfError {
  let (kind, params) = match scale {
    Identity => return 0
    Linear(gain, bias) => (1, [bias, gain])
    Table(knots, interpolate) => (if interpolate { 4 } else { 5 }, knots)
  }
  ignore(@cc.rule(kind, params))
  let body = @buffer.Buffer()
  body.write_byte(kind.to_byte())
  body.write_bytesview(Bytes::make(5, 0))
  body.write_uint16_le(params.length().to_uint16())
  body.write_bytesview(Bytes::make(16, 0))
  for value in params {
    body.write_double_le(value)
  }
  self.add("CC", [0, unit, 0, 0], body.to_bytes())
}

///|
fn Builder::channel(
  self : Builder,
  column : Column,
  pos : Int32,
  next : Int32,
  source : Int32,
  master : Bool,
) -> Int32 raise @bin.MdfError {
  let body = @buffer.Buffer()
  body.write_byte(if master { 2 } else { 0 })
  body.write_byte(if master { 1 } else { 0 })
  body.write_byte(column.dtype.to_byte())
  body.write_byte(0)
  body.write_int_le(pos)
  body.write_int_le(column.width)
  body.write_bytesview(Bytes::make(60, 0))
  let unit = self.text(column.unit)
  let conversion = self.scale(column.scale, unit)
  self.add(
    "CN",
    [next, 0, self.text(column.name), source, conversion, 0, unit, 0],
    body.to_bytes(),
  )
}

///|
fn emit(
  out : @buffer.Buffer,
  column : Column,
  row : Int32,
) -> Unit raise @bin.MdfError {
  let width = column.width
  let word = match (column.dtype, column.values[row]) {
    (0 | 1, Unsigned(value)) => {
      guard width == 64 || value < 1UL << width else {
        raise @bin.Fault(0L, "CN", "unsigned overflow")
      }
      value
    }
    (2 | 3, Signed(value)) => {
      let shift = 64 - width
      guard value << shift >> shift == value else {
        raise @bin.Fault(0L, "CN", "signed overflow")
      }
      value.reinterpret_as_uint64()
    }
    (4 | 5, Real(value)) =>
      if width == 32 {
        Float::from_double(value).reinterpret_as_uint().to_uint64()
      } else {
        value.reinterpret_as_uint64()
      }
    _ => raise @bin.Fault(0L, "CN", "wrong sample type for \{column.name}")
  }
  for index in 0..<(width / 8) {
    let shift = if column.dtype % 2 == 0 {
      index * 8
    } else {
      width - 8 - index * 8
    }
    out.write_byte((word >> shift).to_int().to_byte())
  }
}

///|
fn Builder::payload(
  self : Builder,
  data : Bytes,
  storage : Storage,
  stride : Int32,
) -> Int32 raise @bin.MdfError {
  let (kind, columns, packed) = match storage {
    Plain => return self.add("DT", [], data)
    Zlib => (0, 0, @compress.store(data))
    Transposed =>
      (1, stride, @compress.store(@compress.transpose(data, stride)))
  }
  let body = @buffer.Buffer()
  body.write_bytesview(b"DT")
  body.write_byte(kind.to_byte())
  body.write_byte(0)
  body.write_int_le(columns)
  body.write_int64_le(data.length().to_int64())
  body.write_int64_le(packed.length().to_int64())
  body.write_bytesview(packed)
  self.add("DZ", [], body.to_bytes())
}

///|
fn Builder::group(
  self : Builder,
  group : Group,
  next : Int32,
  storage : Storage,
) -> Int32 raise @bin.MdfError {
  let count = group.timestamps.length()
  guard count > 0 && group.columns.length() <= 8191 else {
    raise @bin.Fault(0L, "CG", "empty or oversized group")
  }
  let mut stride = 8
  for column in group.columns {
    guard column.name != "" &&
      column.values.length() == count &&
      column.dtype >= 0 &&
      column.dtype <= 5 &&
      column.width is (8 | 16 | 32 | 64) &&
      (column.dtype < 4 || column.width >= 32) else {
      raise @bin.Fault(0L, "CN", "invalid column")
    }
    stride += column.width / 8
  }
  guard count <= (67108864 - self.out.length()) / stride else {
    raise @bin.Fault(0L, "DT", "writer budget")
  }
  let records = @buffer.Buffer()
  for index, timestamp in group.timestamps {
    guard timestamp.is_finite() &&
      (index == 0 || timestamp >= group.timestamps[index - 1]) else {
      raise @bin.Fault(0L, "CN", "invalid time axis")
    }
    records.write_double_le(timestamp)
    for column in group.columns {
      emit(records, column, index)
    }
  }
  let data = self.payload(records.to_bytes(), storage, stride)
  let name = self.text(group.name)
  let source = self.add("SI", [name, 0, 0], b"\x01\x00\x00\x00\x00\x00\x00\x00")
  let mut channel = 0
  let mut pos = stride
  for index = group.columns.length() - 1; index >= 0; index = index - 1 {
    let column = group.columns[index]
    pos -= column.width / 8
    channel = self.channel(column, pos, channel, source, false)
    guard self.out.length() <= 83886080 else {
      raise @bin.Fault(0L, "CG", "writer metadata budget")
    }
  }
  let time : Column = {
    name: "time",
    unit: "s",
    dtype: 4,
    width: 64,
    values: [],
    scale: Identity,
  }
  channel = self.channel(time, 0, channel, source, true)
  let body = @buffer.Buffer()
  body.write_int64_le(1L)
  body.write_int64_le(count.to_int64())
  body.write_int64_le(0L)
  body.write_int_le(stride)
  body.write_int_le(0)
  let cg = self.add("CG", [0, channel, name, source, 0, 0], body.to_bytes())
  self.add("DG", [next, cg, data, 0], Bytes::make(8, 0))
}

///|
pub fn write(
  groups : Array[Group],
  storage~ : Storage = Plain,
  timestamp_ns~ : UInt64 = 0UL,
) -> Bytes raise @bin.MdfError {
  guard !groups.is_empty() && groups.length() <= 4096 else {
    raise @bin.Fault(0L, "HD", "invalid group count")
  }
  let builder : Builder = { out: @buffer.Buffer(), }
  let meta = builder.text(
    "<FHcomment><TX>Created by moonmdf4</TX><tool_id>moonmdf4</tool_id><tool_vendor>MoonMDF4 Contributors</tool_vendor><tool_version>0.1.0</tool_version></FHcomment>",
    xml=true,
  )
  let clock = @buffer.Buffer()
  clock.write_uint64_le(timestamp_ns)
  clock.write_bytesview(Bytes::make(8, 0))
  let history = builder.add("FH", [0, meta], clock.to_bytes())
  let mut next = 0
  for index = groups.length() - 1; index >= 0; index = index - 1 {
    next = builder.group(groups[index], next, storage)
  }
  let out = @buffer.Buffer()
  out.write_bytesview(b"MDF     4.10    moonmdf4")
  out.write_int_le(0)
  out.write_uint16_le(410)
  out.write_bytesview(Bytes::make(34, 0))
  block(
    out,
    "HD",
    [next, history, 0, 0, 0, 0],
    clock.to_bytes() + Bytes::make(16, 0),
  )
  out.write_bytesview(builder.out.to_bytes())
  out.to_bytes()
}
