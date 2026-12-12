///|
fn Graph::channel(
  self : Graph,
  block : Block,
  bytes : Int32,
  validity : Int32,
) -> Channel raise @bin.MdfError {
  let body = block.body
  let links = block.links
  let kind = body.num(0, 1)
  let dtype = body.num(2, 1, max=10)
  let bit = body.num(3, 1, max=7)
  let pos = body.num(4, 4, max=bytes)
  let width = body.num(8, 4, max=134217728)
  let span = (width + bit + 7) / 8
  guard kind <= 2 && width != 0 && span <= bytes - pos && links[1] == 0L else {
    raise @bin.Fault(
      block.at,
      "CN",
      "invalid record field or unsupported composition",
    )
  }
  let valid = if kind == 1 {
    bit == 0 && (width == 64 || width == 32) && dtype >= 6
  } else if dtype < 4 {
    width <= 64
  } else if dtype <= 5 {
    bit == 0 && (width == 32 || width == 64)
  } else {
    bit == 0 && width % 8 == 0
  }
  guard valid else {
    raise @bin.Fault(body.base, "CN", "invalid field type/width")
  }
  let flags = body.word(12, 4)
  let invalid = if (flags & 2UL) != 0UL {
    Some(body.num(16, 4, max=validity * 8 - 1))
  } else {
    None
  }
  let rule = if links[4] != 0L {
    self.conversion(self.block(links[4], "CC"))
  } else {
    @cc.identity()
  }
  let unit = self.text(links[6])
  {
    address: block.at,
    name: self.text(links[2]),
    unit: if rule.unit == "" {
      unit
    } else {
      rule.unit
    },
    source: self.source(links[3]),
    comment: self.text(links[7]),
    kind,
    sync: body.num(1, 1),
    dtype,
    pos,
    bit,
    width,
    span,
    invalid,
    all_invalid: (flags & 1UL) != 0UL,
    rule,
    signal: if kind == 1 {
      self.segments(links[5], "SD")
    } else {
      []
    },
  }
}

///|
fn Graph::group(self : Graph, block : Block) -> Group raise @bin.MdfError {
  let body = block.body
  let cycles = body.num(8, 8, max=self.cap.records - self.records)
  self.records += cycles
  let bytes = body.num(24, 4, max=16777216)
  let validity = body.num(28, 4, max=1048576)
  guard bytes > 0 && (body.num(16, 2) & 9) == 0 else {
    raise @bin.Fault(block.at, "CG", "unsupported CG layout")
  }
  let channels = []
  for node in self.chain(block.links[1], "CN") {
    guard self.channels < self.cap.channels else {
      raise @bin.Fault(node.at, "CN", "channel budget")
    }
    self.channels += 1
    channels.push(self.channel(node, bytes, validity))
  }
  {
    address: block.at,
    name: self.text(block.links[2]),
    source: self.source(block.links[3]),
    id: body.word(0, 8),
    cycles,
    bytes,
    stride: bytes + validity,
    channels,
  }
}

///|
fn Graph::data_group(
  self : Graph,
  block : Block,
) -> DataGroup raise @bin.MdfError {
  let id_size = block.body.num(0, 1)
  guard id_size is (0 | 1 | 2 | 4 | 8) else {
    raise @bin.Fault(block.at, "DG", "bad record ID size")
  }
  let groups = []
  let ids = Map([])
  let mut expected = 0L
  for node in self.chain(block.links[1], "CG") {
    let group = self.group(node)
    guard !ids.contains(group.id) && (id_size > 0 || groups.is_empty()) else {
      raise @bin.Fault(node.at, "CG", "ambiguous record ID")
    }
    ids[group.id] = true
    expected += group.cycles.to_int64() * (id_size + group.stride).to_int64()
    groups.push(group)
  }
  let chunks = self.segments(block.links[2], "DT")
  let mut total = 0L
  for chunk in chunks {
    total += chunk.size
  }
  guard total == expected else {
    raise @bin.Fault(block.at, "DG", "declared cycles do not match data length")
  }
  { address: block.at, id_size, groups, chunks, }
}

///|
pub fn index(
  length : Int64,
  read : Reader,
  cap~ : Limits = limits(),
) -> Index raise @bin.MdfError {
  guard length >= 64L &&
    cap.metadata >= 64 &&
    cap.metadata <= 268435456 &&
    cap.samples >= 0 &&
    cap.samples <= 16000000 &&
    cap.output >= 0 &&
    cap.output <= 268435456 &&
    cap.records >= 0 else {
    raise @bin.Fault(0L, "ID", "short file or invalid budget")
  }
  let graph : Graph = {
    read,
    length,
    cap,
    bytes: 0,
    visits: 0,
    channels: 0,
    records: 0,
    active: Map([]),
    rules: Map([]),
  }
  let id = graph.fetch(0L, 64, "ID")
  guard id.data[:8] == b"MDF     " else {
    raise @bin.Fault(0L, "ID", "bad magic")
  }
  let version = id.num(28, 2)
  guard (version == 410 && id.data[8:12] == b"4.10") ||
    (version == 420 && id.data[8:12] == b"4.20") else {
    raise @bin.Fault(8L, "ID", "expected MDF 4.10 or 4.20")
  }
  let header = graph.block(64L, "HD")
  let history : Array[History] = []
  for block in graph.chain(header.links[1], "FH") {
    history.push({
      timestamp: block.body.word(0, 8),
      comment: graph.text(block.links[1]),
    })
  }
  let events : Array[Event] = []
  for block in graph.chain(header.links[4], "EV") {
    events.push({
      name: graph.text(block.links[3]),
      comment: graph.text(block.links[4]),
      kind: block.body.num(0, 1),
      sync_base: block.body.word(16, 8).reinterpret_as_int64(),
      sync_factor: block.body.word(24, 8).reinterpret_as_double(),
    })
  }
  let attachments : Array[Attachment] = []
  for block in graph.chain(header.links[3], "AT") {
    let body = block.body
    let embedded = body.address(32)
    guard embedded <= block.size - 40L else {
      raise @bin.Fault(block.at, "AT", "truncated embedded data")
    }
    attachments.push({
      name: graph.text(block.links[1]),
      mime: graph.text(block.links[2]),
      comment: graph.text(block.links[3]),
      flags: body.num(0, 2),
      md5: body.take(8, 16).to_owned(),
      original: body.address(24),
      embedded,
      offset: body.base + 40L,
    })
  }
  let data = []
  for block in graph.chain(header.links[0], "DG") {
    data.push(graph.data_group(block))
  }
  let comment = graph.text(header.links[5])
  {
    version,
    timestamp: header.body.word(0, 8),
    comment,
    data,
    history,
    events,
    attachments,
    limits: cap,
    metadata_bytes: graph.bytes,
    file_size: length,
  }
}
