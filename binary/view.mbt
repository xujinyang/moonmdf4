///|
#derive(Debug, Eq)
pub(all) suberror MdfError {
  Fault(Int64, String, String)
}

///|
pub(all) struct View {
  data : BytesView
  base : Int64
  tag : String
}

///|
pub fn View::take(
  self : View,
  pos : Int32,
  size : Int32,
) -> BytesView raise MdfError {
  guard pos >= 0 && size >= 0 && pos <= self.data.length() - size else {
    raise Fault(self.base + pos.to_int64(), self.tag, "short field")
  }
  self.data[pos:pos + size]
}

///|
pub fn View::word(
  self : View,
  pos : Int32,
  size : Int32,
  big~ : Bool = false,
) -> UInt64 raise MdfError {
  guard size >= 1 && size <= 8 else {
    raise Fault(self.base, self.tag, "word width")
  }
  let bytes = self.take(pos, size)
  let mut value = 0UL
  for index in 0..<size {
    let at = if big { index } else { size - 1 - index }
    value = (value << 8) | bytes[at].to_uint64()
  }
  value
}

///|
pub fn View::num(
  self : View,
  pos : Int32,
  size : Int32,
  max~ : Int32 = 0x7fffffff,
) -> Int32 raise MdfError {
  let value = self.word(pos, size)
  guard max >= 0 && value <= max.to_uint64() else {
    raise Fault(self.base + pos.to_int64(), self.tag, "field exceeds limit")
  }
  value.to_int()
}

///|
pub fn View::address(self : View, pos : Int32) -> Int64 raise MdfError {
  let value = self.word(pos, 8).reinterpret_as_int64()
  guard value >= 0 else {
    raise Fault(self.base + pos.to_int64(), self.tag, "offset overflow")
  }
  value
}

///|
pub fn View::field(
  self : View,
  pos : Int32,
  offset : Int32,
  width : Int32,
  big~ : Bool,
) -> UInt64 raise MdfError {
  guard offset >= 0 && offset < 8 && width > 0 && width <= 64 else {
    raise Fault(self.base + pos.to_int64(), self.tag, "invalid bit field")
  }
  let size = (width + offset + 7) / 8
  let low = self.word(
    if big && size == 9 {
      pos + 1
    } else {
      pos
    },
    size.min(8),
    big~,
  )
  let mut value = low >> offset
  if size == 9 {
    let high = self.word(if big { pos } else { pos + 8 }, 1)
    value = value | (high << (64 - offset))
  }
  if width == 64 {
    value
  } else {
    value & ((1UL << width) - 1UL)
  }
}

///|
pub fn text(
  bytes : BytesView,
  dtype : Int32,
  base : Int64,
) -> String raise MdfError {
  let wide = dtype == 8 || dtype == 9
  let mut end = 0
  if wide {
    guard bytes.length() % 2 == 0 else {
      raise Fault(base, "CN", "odd UTF-16 length")
    }
    while end < bytes.length() && (bytes[end] != 0 || bytes[end + 1] != 0) {
      end += 2
    }
  } else {
    while end < bytes.length() && bytes[end] != 0 {
      end += 1
    }
  }
  let part = bytes[:end]
  match dtype {
    6 => {
      let out = StringBuilder()
      for byte in part {
        out.write_char(byte.to_char())
      }
      out.to_string()
    }
    7 =>
      @utf8.decode(part) catch {
        _ => raise Fault(base, "TX", "invalid UTF-8")
      }
    8 | 9 =>
      @utf16.decode(part, endianness=if dtype == 8 { Little } else { Big }) catch {
        _ => raise Fault(base, "CN", "invalid UTF-16")
      }
    _ => raise Fault(base, "CN", "unknown string encoding")
  }
}
