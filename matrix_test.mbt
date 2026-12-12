///|
fn field_case(
  width : Int32,
  shift : Int32,
  big : Bool,
  expected : UInt64,
) -> Unit raise {
  let bytes = @hex.decode("a5f1100f70d3e2fe91")
  let view : @bin.View = { data: bytes[:], tag: "CN", base: 0L, }
  assert_eq(view.field(0, shift, width, big~), expected)
  let short : @bin.View = { ..view, data: bytes[:(shift + width - 1) / 8], }
  let rejected = try {
    ignore(short.field(0, shift, width, big~))
    false
  } catch {
    @bin.Fault(_, "CN", _) => true
    _ => false
  }
  assert_true(rejected)
}

///|
fn inflate_case(period : Int32, size : Int32, hex : String) -> Unit raise {
  let stream = @hex.decode(hex)
  let expected = Bytes::makei(size, index => (index % period).to_byte())
  assert_eq(@compress.inflate(stream, size), expected)
  assert_eq(
    @compress.inflate(stream[2:stream.length() - 4], size, raw=true),
    expected,
  )
  let rejected = try {
    ignore(@compress.inflate(stream, size - 1))
    false
  } catch {
    @bin.Fault(_, "DZ", _) => true
    _ => false
  }
  assert_true(rejected)
}

///|
fn column_case(
  storage : @writer.Storage,
  dtype : Int32,
  width : Int32,
  scaled : Bool,
) -> Unit raise {
  let values : Array[@cc.Value] = if dtype < 2 {
    [
      Unsigned(0UL),
      Unsigned(17UL),
      Unsigned(0xffffffffffffffffUL >> (64 - width)),
    ]
  } else if dtype < 4 {
    let high = 0x7fffffffffffffffL >> (64 - width)
    [Signed(-1L - high), Signed(-17L), Signed(high)]
  } else {
    [Real(-0.25), Real(1.5), Real(4096.25)]
  }
  let column : @writer.Column = {
    name: "data",
    unit: "V",
    width,
    dtype,
    values,
    scale: if scaled {
      Linear(2.0, 1.0)
    } else {
      Identity
    },
  }
  let bytes = @writer.write(
    [{ name: "測定", timestamps: [0.0, 1.0, 2.0], columns: [column], }],
    storage~,
  )
  let read = @moonmdf4.memory(bytes)
  let meta = @moonmdf4.index(bytes.length().to_int64(), read)
  let samples = meta.decode(read)[1].samples
  for index, value in values {
    assert_true(samples[index].raw == value)
  }
  let plan = meta.plan("data", start=1, count=1)
  let one = plan.decode(
      plan.ranges().map(part => read(part.offset, part.length)),
    )[0]
  let expected = if !scaled {
    values[1]
  } else if dtype < 2 {
    @cc.Real(35.0)
  } else if dtype < 4 {
    Real(-33.0)
  } else {
    Real(4.0)
  }
  assert_true(one.physical == expected && one.raw == values[1])
}

///|
fn conversion_case(
  kind : Int32,
  input : Int32,
  expected : @cc.Value,
) -> Unit raise {
  let conversion = match kind {
    0 => @cc.identity()
    1 => @cc.rule(1, [1.0, 2.0])
    2 => @cc.rule(2, [1.0, 0.0, 0.0, 0.0, 0.0, 1.0])
    4 | 5 => @cc.rule(kind, [0.0, 2.0, 4.0, 10.0])
    6 => @cc.rule(6, [0.0, 2.0, 9.0, -7.0])
    7 =>
      @cc.rule(7, [0.0, 2.0], refs=[
        Literal("zero"),
        Literal("two"),
        Literal("?"),
      ])
    8 => @cc.rule(8, [0.0, 2.0], refs=[Literal("low"), Literal("?")])
    9 => @cc.rule(9, [0.0, 2.0, -1.0], refs=[Literal("0"), Literal("2")])
    10 =>
      @cc.rule(10, [], refs=[
        Literal("0"),
        Literal("zero"),
        Literal("2"),
        Literal("two"),
        Literal("?"),
      ])
    _ => @cc.rule(11, [], refs=[Literal("A"), Literal("B")], masks=[1UL, 2UL])
  }
  let raw = if kind == 9 || kind == 10 {
    @cc.Text(input.to_string())
  } else {
    @cc.Signed(input.to_int64())
  }
  assert_true(conversion.apply(raw) == expected)
}
