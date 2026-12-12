///|
fn measurement(storage : @writer.Storage) -> Bytes raise @bin.MdfError {
  let voltage : @writer.Column = {
    name: "V",
    unit: "V",
    dtype: 3,
    width: 16,
    values: [Signed(-10L), Signed(0L), Signed(8L)],
    scale: Linear(0.5, 1.0),
  }
  let state : @writer.Column = {
    name: "state",
    unit: "",
    dtype: 0,
    width: 8,
    values: [Unsigned(1UL), Unsigned(2UL), Unsigned(4UL)],
    scale: Table([1.0, 10.0, 4.0, 16.0], true),
  }
  @writer.write(
    [{ name: "pack", timestamps: [0.0, 0.5, 1.0], columns: [voltage, state], }],
    storage~,
  )
}

///|
test "physical time probes use half-open bounds and share a DZ" {
  for mode in [@writer.Plain, Zlib, Transposed] {
    let file = measurement(mode)
    let read = @moonmdf4.memory(file)
    let meta = @moonmdf4.index(file.length().to_int64(), read)
    let mut calls = 0
    let plan = meta.time_plan("V", from=0.5, until=1.0, (at, size) => {
      calls += 1
      read(at, size)
    })
    assert_eq(plan.start, 1)
    assert_eq(plan.count, 1)
    assert_true(plan.read(read)[0].physical == Real(1.0))
    if !(mode is Plain) {
      assert_eq(calls, 1)
    }
  }
}

///|
test "a sparse DT above 4 GiB needs no file-sized buffer" {
  let file = measurement(Plain)
  let original = @moonmdf4.memory(file)
  let meta = @moonmdf4.index(file.length().to_int64(), original)
  let group = meta.data[0]
  let remote = 4294967552L
  let original_dt = group.chunks[0].offset - 24L
  let mut payload_reads = 0
  let sparse : @moonmdf4.Reader = (offset, size) => {
    if offset >= remote {
      if offset >= remote + 24L {
        payload_reads += size
      }
      return original(original_dt + (offset - remote), size)
    }
    let bytes = original(offset, size)
    let link = group.address + 40L - offset
    Bytes::makei(size, index => {
      let shift = index.to_int64() - link
      if shift >= 0L && shift < 8L {
        (remote >> (shift.to_int() * 8)).to_int().to_byte()
      } else {
        bytes[index]
      }
    })
  }
  let catalog = @moonmdf4.index(remote + 57L, sparse)
  assert_eq(payload_reads, 0)
  let plan = catalog.plan("V", start=2, count=1)
  assert_eq(plan.ranges()[0].offset, remote + 54L)
  assert_true(plan.read(sparse)[0].physical == Real(5.0))
  assert_eq(payload_reads, 2)
}

///|
test "three storage modes and exact sparse windows" {
  for mode in [@writer.Plain, Zlib, Transposed] {
    let data = measurement(mode)
    let read = @moonmdf4.memory(data)
    let calls = []
    let meta = @moonmdf4.index(data.length().to_int64(), (offset, size) => {
      calls.push((offset, size))
      read(offset, size)
    })
    let segment = meta.data[0].chunks[0]
    for call in calls {
      assert_true(
        call.0 + call.1.to_int64() <= segment.offset ||
        call.0 >= segment.offset + segment.stored,
      )
    }
    let series = meta.decode(read)
    assert_eq(series.length(), 3)
    assert_true(series[1].samples[0].raw == @cc.Signed(-10L))
    assert_true(series[2].samples[1].physical == Real(12.0))
    let plan = meta.plan("V", start=1, count=2)
    let requests = plan.ranges()
    if mode is Plain {
      assert_eq(requests.length(), 2)
      assert_eq(requests[0].length, 2)
      assert_eq(requests[0].offset, segment.offset + 19L)
    } else {
      assert_eq(requests.length(), 1)
    }
    let samples = plan.decode(
      requests.map(item => read(item.offset, item.length)),
    )
    assert_true(samples[0].physical == Real(1.0))
    assert_true(samples[1].physical == Real(5.0))
    assert_eq(meta.plan("V", start=3, count=0).decode([]).length(), 0)
  }
}

///|
test "resource limits, missing parts, invalid and oversize windows" {
  let bytes = measurement(Zlib)
  let read = @moonmdf4.memory(bytes)
  let meta = @moonmdf4.index(bytes.length().to_int64(), read)
  let plan = meta.plan("V", start=0, count=1)
  let bad = try {
    ignore(plan.decode([]))
    false
  } catch {
    @bin.Fault(_, _, _) => true
  }
  assert_true(bad)
  for
    cap in [
      { ..@moonmdf4.limits(), records: 2, },
      { ..@moonmdf4.limits(), channels: 1, },
      { ..@moonmdf4.limits(), blocks: 1, },
      { ..@moonmdf4.limits(), output: 1, },
      { ..@moonmdf4.limits(), samples: 1, },
    ] {
    let rejected = try {
      ignore(@moonmdf4.parse(bytes, cap~))
      false
    } catch {
      @bin.Fault(_, _, _) => true
    }
    assert_true(rejected)
  }
  for start in [-1, 2, 2147483647] {
    let rejected = try {
      ignore(meta.plan("V", start~, count=2))
      false
    } catch {
      @bin.Fault(_, _, _) => true
    }
    assert_true(rejected)
  }
}
