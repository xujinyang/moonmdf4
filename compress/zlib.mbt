///|
fn adler(data : BytesView) -> UInt32 {
  let mut low = 1U
  let mut high = 0U
  for byte in data {
    low = (low + byte.to_uint()) % 65521U
    high = (high + low) % 65521U
  }
  (high << 16) | low
}

///|
pub fn store(data : BytesView) -> Bytes {
  let out = @buffer.Buffer()
  out.write_bytesview(b"\x78\x01")
  let mut pos = 0
  while true {
    let size = (data.length() - pos).min(65535)
    let last = size + pos == data.length()
    out.write_byte(if last { 1 } else { 0 })
    out.write_uint16_le(size.to_uint16())
    out.write_uint16_le((65535 - size).to_uint16())
    out.write_bytesview(data[pos:pos + size])
    if last {
      break
    }
    pos += size
  }
  out.write_uint_be(adler(data))
  out.to_bytes()
}

///|
pub fn transpose(
  data : BytesView,
  columns : Int32,
  undo~ : Bool = false,
  base~ : Int64 = 0L,
) -> Bytes raise @bin.MdfError {
  guard columns > 0 else {
    raise @bin.Fault(base, "DZ", "invalid transpose width")
  }
  let rows = data.length() / columns
  Bytes::makei(data.length(), fn(index) {
    if index >= rows * columns {
      data[index]
    } else if undo {
      data[index % columns * rows + index / columns]
    } else {
      data[index % rows * columns + index / rows]
    }
  })
}
