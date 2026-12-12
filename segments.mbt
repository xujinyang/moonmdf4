///|
fn Graph::segment(
  self : Graph,
  block : Block,
  tag : String,
  logical : Int64,
) -> Segment raise @bin.MdfError {
  let body = block.body
  if block.tag == tag {
    return {
      offset: body.base,
      stored: block.size,
      logical,
      size: block.size,
      zip: -1,
      columns: 0,
    }
  }
  guard block.tag == "DZ" && @bin.text(body.take(0, 2), 6, body.base) == tag else {
    raise @bin.Fault(block.at, tag, "unexpected payload type")
  }
  let zip = body.num(2, 1, max=1)
  let columns = body.num(4, 4)
  let size = body.num(8, 8, max=self.cap.output).to_int64()
  let stored = body.address(16)
  guard stored == block.size - 24L && (zip == 0 || columns > 0) else {
    raise @bin.Fault(block.at, "DZ", "compressed size or columns")
  }
  { offset: body.base + 24L, stored, logical, size, zip, columns, }
}

///|
fn Graph::segments(
  self : Graph,
  root : Int64,
  tag : String,
) -> Array[Segment] raise @bin.MdfError {
  if root == 0L {
    return []
  }
  let head = self.block(root, "*")
  let start = match head.tag {
    "HL" => {
      guard head.links[0] != 0L && head.body.num(2, 1) <= 1 else {
        raise @bin.Fault(root, "HL", "invalid list header")
      }
      head.links[0]
    }
    "DL" => root
    _ => return [self.segment(head, tag, 0L)]
  }
  let chunks = []
  let mut logical = 0L
  for block in self.chain(start, "DL") {
    let count = block.body.num(4, 4, max=65535)
    guard count > 0 && count == block.links.length() - 1 else {
      raise @bin.Fault(block.at, "DL", "count mismatch")
    }
    let equal = (block.body.num(0, 1) & 1) != 0
    let unit = block.body.address(8)
    for index in 0..<count {
      let data = self.block(block.links[index + 1], "*")
      let chunk = self.segment(data, tag, logical)
      let final_chunk = index == count - 1 && block.links[0] == 0L
      if equal {
        guard chunk.size == unit || (final_chunk && chunk.size <= unit) else {
          raise @bin.Fault(block.at, "DL", "inconsistent data length")
        }
      } else {
        guard block.body.address(8 + index * 8) == logical else {
          raise @bin.Fault(block.at, "DL", "discontinuous offsets")
        }
      }
      guard chunk.size <= 0x7fffffffffffffffL - logical else {
        raise @bin.Fault(block.at, "DL", "logical size overflow")
      }
      chunks.push(chunk)
      logical += chunk.size
    }
  }
  chunks
}
