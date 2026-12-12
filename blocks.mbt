///|
priv struct Graph {
  read : Reader
  length : Int64
  cap : Limits
  mut bytes : Int32
  mut visits : Int32
  mut channels : Int32
  mut records : Int32
  active : Map[Int64, Bool]
  rules : Map[Int64, @cc.Rule]
}

///|
priv struct Block {
  at : Int64
  tag : String
  links : Array[Int64]
  body : @bin.View
  size : Int64
}

///|
fn Graph::fetch(
  self : Graph,
  at : Int64,
  size : Int32,
  tag : String,
) -> @bin.View raise @bin.MdfError {
  guard at >= 0L && size >= 0 && at <= self.length - size.to_int64() else {
    raise @bin.Fault(at, tag, "truncated block")
  }
  guard size <= self.cap.metadata - self.bytes else {
    raise @bin.Fault(at, tag, "metadata budget")
  }
  self.bytes += size
  let bytes = (self.read)(at, size)
  guard bytes.length() == size else { raise @bin.Fault(at, tag, "short read") }
  { data: bytes[:], base: at, tag, }
}

///|
fn Graph::block(
  self : Graph,
  at : Int64,
  expected : String,
) -> Block raise @bin.MdfError {
  guard at >= 64L && at % 8L == 0L && self.visits < self.cap.blocks else {
    raise @bin.Fault(at, expected, "unaligned link or block budget")
  }
  self.visits += 1
  let head = self.fetch(at, 24, expected)
  guard head.data[:2] == b"##" else {
    raise @bin.Fault(at, expected, "invalid block ID")
  }
  let tag = @bin.text(head.data[2:4], 6, at + 2L)
  let (min_links, min_bytes) = match tag {
    "HD" => (6, 32)
    "DG" => (4, 8)
    "CG" => (6, 32)
    "CN" => (8, 72)
    "CC" => (4, 24)
    "FH" => (2, 16)
    "EV" => (5, 32)
    "AT" => (4, 40)
    "SI" => (3, 8)
    "HL" | "DL" => (1, 8)
    "DZ" => (0, 24)
    "DT" | "SD" | "TX" | "MD" => (0, 0)
    _ => raise @bin.Fault(at, expected, "unknown block \{tag}")
  }
  guard expected == "*" || expected == tag else {
    raise @bin.Fault(at, expected, "found \{tag}")
  }
  let length = head.address(8)
  let count = head.num(16, 8, max=65536)
  let prefix = 24 + count * 8
  guard count >= min_links &&
    (min_links != 0 || count == 0) &&
    length >= (prefix + min_bytes).to_int64() &&
    length <= self.length - at else {
    raise @bin.Fault(at, tag, "bad length or link count")
  }
  let size = length - prefix.to_int64()
  let fetched = match tag {
    "DT" | "SD" | "DZ" | "AT" => min_bytes
    _ => {
      guard size <= 2097152L else {
        raise @bin.Fault(at, tag, "oversized metadata")
      }
      size.to_int()
    }
  }
  let rest = self.fetch(at + 24L, count * 8 + fetched, tag)
  let links = Array::makei(count, index => {
    let dest = rest.address(index * 8)
    guard dest == 0L ||
      (dest >= 64L && dest % 8L == 0L && dest <= self.length - 24L) else {
      raise @bin.Fault(
        rest.base + (index * 8).to_int64(),
        tag,
        "link outside file",
      )
    }
    dest
  })
  let body : @bin.View = {
    data: rest.data[count * 8:],
    base: at + prefix.to_int64(),
    tag,
  }
  { at, tag, links, body, size, }
}

///|
fn Graph::chain(
  self : Graph,
  start : Int64,
  tag : String,
) -> Array[Block] raise @bin.MdfError {
  let seen = Map([])
  let blocks = []
  let mut at = start
  while at != 0L {
    guard !seen.contains(at) && blocks.length() < self.cap.hops else {
      raise @bin.Fault(at, tag, "cycle or hop limit")
    }
    seen[at] = true
    let block = self.block(at, tag)
    blocks.push(block)
    at = block.links[0]
  }
  blocks
}

///|
fn Block::text(self : Block) -> String raise @bin.MdfError {
  guard self.tag == "TX" || self.tag == "MD" else {
    raise @bin.Fault(self.at, "TX", "expected text")
  }
  @bin.text(self.body.data, 7, self.body.base)
}

///|
fn Graph::text(self : Graph, at : Int64) -> String raise @bin.MdfError {
  if at == 0L {
    ""
  } else {
    self.block(at, "*").text()
  }
}

///|
fn Graph::source(self : Graph, at : Int64) -> Source? raise @bin.MdfError {
  if at == 0L {
    return None
  }
  let block = self.block(at, "SI")
  Some({
    name: self.text(block.links[0]),
    path: self.text(block.links[1]),
    comment: self.text(block.links[2]),
    kind: block.body.num(0, 1),
    bus: block.body.num(1, 1),
  })
}

///|
fn Graph::conversion(
  self : Graph,
  block : Block,
) -> @cc.Rule raise @bin.MdfError {
  let at = block.at
  if self.rules.get(at) is Some(cached) {
    return cached
  }
  guard !self.active.contains(at) && self.active.length() < 32 else {
    raise @bin.Fault(at, "CC", "reference cycle or depth")
  }
  self.active[at] = true
  let body = block.body
  let kind = body.num(0, 1)
  let references = body.num(4, 2, max=8192)
  let count = body.num(6, 2)
  guard block.links.length() == references + 4 &&
    body.data.length() == 24 + count * 8 else {
    raise @bin.Fault(at, "CC", "parameter length mismatch")
  }
  let refs : Array[@cc.Reference] = []
  for link in block.links[4:] {
    if link == 0L {
      refs.push(Literal(""))
      continue
    }
    let child = self.block(link, "*")
    refs.push(
      if child.tag == "CC" {
        Nested(self.conversion(child))
      } else {
        Literal(child.text())
      },
    )
  }
  let params = []
  let masks = []
  for index in 0..<count {
    let word = body.word(24 + index * 8, 8)
    if kind == 11 {
      masks.push(word)
    } else {
      params.push(word.reinterpret_as_double())
    }
  }
  let rule = @cc.rule(
    kind,
    params,
    refs~,
    masks~,
    name=self.text(block.links[0]),
    unit=self.text(block.links[1]),
    address=at,
  )
  self.rules[at] = rule
  self.active.remove(at)
  rule
}
