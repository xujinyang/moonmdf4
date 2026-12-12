///|
priv struct Bits {
  data : BytesView
  base : Int64
  mut pos : Int32
  mut pool : Int32
  mut left : Int32
}

///|
fn Bits::error(self : Bits, reason : String) -> @bin.MdfError {
  @bin.Fault(self.base + self.pos.to_int64(), "DZ", reason)
}

///|
fn Bits::take(self : Bits, count : Int32) -> Int32 raise @bin.MdfError {
  while self.left < count {
    guard self.pos < self.data.length() else {
      raise self.error("short deflate stream")
    }
    self.pool = self.pool | (self.data[self.pos].to_int() << self.left)
    self.pos += 1
    self.left += 8
  }
  let value = self.pool & ((1 << count) - 1)
  self.pool = self.pool >> count
  self.left -= count
  value
}

///|
priv struct Tree {
  counts : Array[Int32]
  order : Array[Int32]
}

///|
fn Bits::tree(
  self : Bits,
  widths : ArrayView[Int32],
  strict~ : Bool = false,
) -> Tree raise @bin.MdfError {
  let counts = Array::make(16, 0)
  for width in widths {
    if width > 0 {
      counts[width] += 1
    }
  }
  let mut space = 1
  let order = []
  for width in 1..<=15 {
    space = 2 * space - counts[width]
    guard space >= 0 else { raise self.error("oversubscribed Huffman tree") }
    if counts[width] != 0 {
      for symbol, len in widths {
        if len == width {
          order.push(symbol)
        }
      }
    }
  }
  guard space == 0 ||
    (!strict && order.length() <= 1 && counts[1] == order.length()) else {
    raise self.error("incomplete Huffman tree")
  }
  { counts, order, }
}

///|
fn Bits::symbol(self : Bits, tree : Tree) -> Int32 raise @bin.MdfError {
  let mut rank = 0
  let mut start = 0
  for width in 1..<=15 {
    rank = rank * 2 + self.take(1)
    if rank < tree.counts[width] {
      return tree.order[start + rank]
    }
    rank -= tree.counts[width]
    start += tree.counts[width]
  }
  raise self.error("unassigned Huffman code")
}

///|
fn Bits::tables(self : Bits, fixed : Bool) -> (Tree, Tree) raise @bin.MdfError {
  if fixed {
    let lengths = Array::makei(288, fn(index) {
      if index < 144 {
        8
      } else if index < 256 {
        9
      } else if index < 280 {
        7
      } else {
        8
      }
    })
    return (self.tree(lengths), self.tree(Array::make(32, 5)))
  }
  let literals = self.take(5) + 257
  let distances = self.take(5) + 1
  guard literals <= 286 && distances <= 30 else {
    raise self.error("reserved alphabet size")
  }
  let count = self.take(4) + 4
  let permutation = [
    16, 17, 18, 0, 8, 7, 9, 6, 10, 5, 11, 4, 12, 3, 13, 2, 14, 1, 15,
  ]
  let header = Array::make(19, 0)
  for index in 0..<count {
    header[permutation[index]] = self.take(3)
  }
  let codes = self.tree(header, strict=true)
  let widths = []
  while widths.length() < literals + distances {
    let code = self.symbol(codes)
    let (width, repeat) = match code {
      16 => {
        guard widths.length() > 0 else {
          raise self.error("missing previous code")
        }
        (widths[widths.length() - 1], self.take(2) + 3)
      }
      17 => (0, self.take(3) + 3)
      18 => (0, self.take(7) + 11)
      _ => (code, 1)
    }
    guard repeat <= literals + distances - widths.length() else {
      raise self.error("code repeat overflow")
    }
    for _ in 0..<repeat {
      widths.push(width)
    }
  }
  guard widths[256] != 0 else { raise self.error("no end code") }
  (self.tree(widths[:literals]), self.tree(widths[literals:]))
}

///|
fn decode(
  stream : Bits,
  expected : Int32,
  window : Int32,
) -> Bytes raise @bin.MdfError {
  let out : FixedArray[Byte] = FixedArray::make(expected, 0)
  let mut used = 0
  let mut last = false
  let lengths = [
    3, 4, 5, 6, 7, 8, 9, 10, 11, 13, 15, 17, 19, 23, 27, 31, 35, 43, 51, 59, 67,
    83, 99, 115, 131, 163, 195, 227, 258,
  ]
  while !last {
    last = stream.take(1) == 1
    let kind = stream.take(2)
    if kind == 0 {
      stream.pool = 0
      stream.left = 0
      let size = stream.take(16)
      guard stream.take(16) + size == 65535 &&
        size <= expected - used &&
        size <= stream.data.length() - stream.pos else {
        raise stream.error("invalid stored block")
      }
      out.blit_from_bytesview(used, stream.data[stream.pos:stream.pos + size])
      used += size
      stream.pos += size
      continue
    }
    guard kind != 3 else { raise stream.error("reserved deflate type") }
    let (symbols, offsets) = stream.tables(kind == 1)
    while true {
      let code = stream.symbol(symbols)
      if code == 256 {
        break
      }
      guard used < expected else {
        raise stream.error("output exceeds declaration")
      }
      if code < 256 {
        out[used] = code.to_byte()
        used += 1
      } else {
        guard code <= 285 else { raise stream.error("reserved length") }
        let extra = if code < 265 || code == 285 { 0 } else { (code - 261) / 4 }
        let size = lengths[code - 257] + stream.take(extra)
        let dist = stream.symbol(offsets)
        guard dist < 30 else { raise stream.error("reserved distance") }
        let shift = dist / 2 - 1
        let back = if dist < 4 {
          dist + 1
        } else {
          ((2 + dist % 2) << shift) + 1 + stream.take(shift)
        }
        guard back <= used && back <= window && size <= expected - used else {
          raise stream.error("invalid match")
        }
        for _ in 0..<size {
          out[used] = out[used - back]
          used += 1
        }
      }
    }
  }
  guard used == expected && stream.pos == stream.data.length() else {
    raise stream.error("size mismatch or trailing bytes")
  }
  Bytes::from_array(out)
}

///|
pub fn inflate(
  data : BytesView,
  expected : Int32,
  limit~ : Int32 = 67108864,
  base~ : Int64 = 0L,
  raw~ : Bool = false,
) -> Bytes raise @bin.MdfError {
  guard expected >= 0 && expected <= limit && expected <= 268435456 else {
    raise @bin.Fault(base, "DZ", "decompression budget")
  }
  if raw {
    return decode({ data, base, pos: 0, pool: 0, left: 0, }, expected, 32768)
  }
  guard data.length() >= 6 else { raise @bin.Fault(base, "DZ", "short zlib") }
  let cmf = data[0].to_int()
  let flags = data[1].to_int()
  guard cmf % 16 == 8 &&
    cmf < 128 &&
    (flags & 32) == 0 &&
    (cmf * 256 + flags) % 31 == 0 else {
    raise @bin.Fault(base, "DZ", "bad zlib header or dictionary")
  }
  let end = data.length() - 4
  let out = decode(
    { data: data[2:end], base: base + 2L, pos: 0, pool: 0, left: 0, },
    expected,
    1 << (8 + cmf / 16),
  )
  let trailer : @bin.View = { data, base, tag: "DZ", }
  guard trailer.word(end, 4, big=true) == adler(out).to_uint64() else {
    raise @bin.Fault(base + end.to_int64(), "DZ", "Adler-32 mismatch")
  }
  out
}
