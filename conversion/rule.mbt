///|
#derive(Debug, Eq)
pub(all) enum Value {
  Unsigned(UInt64)
  Signed(Int64)
  Real(Double)
  Text(String)
  Blob(Bytes)
}

///|
pub(all) enum Reference {
  Literal(String)
  Nested(Rule)
}

///|
pub struct Rule {
  kind : Int32
  name : String
  unit : String
  address : Int64
  priv params : Array[Double]
  priv refs : Array[Reference]
  priv masks : Array[UInt64]
  priv depth : Int32
  priv cost : Int32
}

///|
pub fn identity() -> Rule {
  {
    kind: 0,
    name: "",
    unit: "",
    address: 0L,
    params: [],
    refs: [],
    masks: [],
    depth: 0,
    cost: 1,
  }
}

///|
pub fn rule(
  kind : Int32,
  params : Array[Double],
  refs~ : Array[Reference] = [],
  masks~ : Array[UInt64] = [],
  name~ : String = "",
  unit~ : String = "",
  address~ : Int64 = 0L,
) -> Rule raise @bin.MdfError {
  let count = params.length()
  let links = refs.length()
  let valid = match kind {
    0 => count == 0 && links == 0
    1 => count == 2 && links == 0
    2 => count == 6 && links == 0
    3 => count == 0 && links == 1
    4 | 5 => count >= 2 && count % 2 == 0 && links == 0
    6 => count % 3 == 1 && links == 0
    7 => links == count + 1
    8 => links > 0 && count == (links - 1) * 2
    9 => count == links + 1
    10 => links % 2 == 1 && count == 0
    11 => count == 0 && links == masks.length()
    _ => false
  }
  guard valid &&
    count <= 65535 &&
    links <= 8192 &&
    (kind == 11 || masks.is_empty()) else {
    raise @bin.Fault(address, "CC", "bad parameter shape for type \{kind}")
  }
  if kind == 4 || kind == 5 {
    for index = 2; index < count; index = index + 2 {
      guard params[index] > params[index - 2] else {
        raise @bin.Fault(address, "CC", "unordered knots")
      }
    }
  }
  let mut depth = 1
  let mut cost = 1
  for index, item in refs {
    if item is Nested(child) {
      guard kind == 7 ||
        kind == 8 ||
        kind == 11 ||
        (kind == 10 && index % 2 == 1) else {
        raise @bin.Fault(address, "CC", "expected text reference")
      }
      depth = depth.max(child.depth + 1)
      cost += child.cost
    } else {
      cost += 1
    }
    guard depth <= 32 && cost <= 16384 else {
      raise @bin.Fault(address, "CC", "nested conversion budget")
    }
  }
  {
    kind,
    name,
    unit,
    address,
    params: params.copy(),
    refs: refs.copy(),
    masks: masks.copy(),
    depth,
    cost,
  }
}

///|
pub fn Rule::formula(self : Rule) -> String? {
  if self.kind == 3 && self.refs[0] is Literal(expr) {
    Some(expr)
  } else {
    None
  }
}

///|
fn Reference::resolve(
  self : Reference,
  raw : Value,
) -> Value raise @bin.MdfError {
  match self {
    Literal(text) => Text(text)
    Nested(child) => child.apply(raw)
  }
}

///|
fn Rule::lookup(self : Rule, number : Double) -> Double {
  let table = self.params
  let mut left = 0
  let mut right = table.length() / 2
  while left < right {
    let mid = (left + right) / 2
    if table[2 * mid] < number {
      left = mid + 1
    } else {
      right = mid
    }
  }
  let pos = left * 2
  if pos == 0 {
    return table[1]
  }
  if pos == table.length() {
    return table[pos - 1]
  }
  let low = number - table[pos - 2]
  let high = table[pos] - number
  if self.kind == 5 {
    if low <= high {
      table[pos - 1]
    } else {
      table[pos + 1]
    }
  } else {
    table[pos - 1] + (table[pos + 1] - table[pos - 1]) * (low / (low + high))
  }
}

///|
fn Rule::bits(self : Rule, raw : Value) -> Value raise @bin.MdfError {
  let bits = match raw {
    Unsigned(value) => value
    Signed(value) => value.reinterpret_as_uint64()
    _ => raise @bin.Fault(self.address, "CC", "bitfield needs integer")
  }
  let labels = []
  let mut size = 0
  for index, mask in self.masks {
    let masked = bits & mask
    let label = match self.refs[index] {
      Literal(text) => if masked == 0UL { "" } else { text }
      Nested(child) => {
        guard child.apply(Unsigned(masked)) is Text(text) else {
          raise @bin.Fault(self.address, "CC", "bitfield needs text result")
        }
        if child.name == "" {
          text
        } else {
          child.name + "=" + text
        }
      }
    }
    if label != "" {
      size += label.length()
      guard size <= 1048576 else {
        raise @bin.Fault(self.address, "CC", "label budget")
      }
      labels.push(label)
    }
  }
  Text(labels.join("|"))
}

///|
pub fn Rule::apply(self : Rule, raw : Value) -> Value raise @bin.MdfError {
  let values = self.params
  let refs = self.refs
  let last = values.length() - 1
  match self.kind {
    0 => return raw
    3 =>
      raise @bin.Fault(self.address, "CC", "formula evaluation not supported")
    9 | 10 => {
      guard raw is Text(input) else {
        raise @bin.Fault(self.address, "CC", "expected text input")
      }
      if self.kind == 9 {
        for index, item in refs {
          if item is Literal(key) && key == input {
            return Real(values[index])
          }
        }
        return Real(values[last])
      }
      for index = 0; index < refs.length() - 1; index = index + 2 {
        if refs[index] is Literal(key) && key == input {
          return refs[index + 1].resolve(raw)
        }
      }
      return refs[refs.length() - 1].resolve(raw)
    }
    11 => return self.bits(raw)
    _ => ()
  }
  let number = match raw {
    Real(value) => value
    Signed(value) => value.to_double()
    Unsigned(value) => value.to_double()
    _ => raise @bin.Fault(self.address, "CC", "expected numeric input")
  }
  match self.kind {
    1 => Real(values[0] + values[1] * number)
    2 => {
      let numerator = (values[0] * number + values[1]) * number + values[2]
      let denominator = (values[3] * number + values[4]) * number + values[5]
      guard denominator != 0.0 else {
        raise @bin.Fault(self.address, "CC", "zero rational denominator")
      }
      Real(numerator / denominator)
    }
    4 | 5 => Real(self.lookup(number))
    6 | 8 => {
      let stride = if self.kind == 6 { 3 } else { 2 }
      for index in 0..<(values.length() / stride) {
        let pos = index * stride
        let upper = values[pos + 1]
        if values[pos] <= number &&
          (number < upper || (!(raw is Real(_)) && number == upper)) {
          return if self.kind == 6 {
            Real(values[pos + 2])
          } else {
            refs[index].resolve(raw)
          }
        }
      }
      if self.kind == 6 {
        Real(values[last])
      } else {
        refs[refs.length() - 1].resolve(raw)
      }
    }
    _ => {
      for index, key in values {
        if key == number {
          return refs[index].resolve(raw)
        }
      }
      refs[refs.length() - 1].resolve(raw)
    }
  }
}
