///|
test "parse DT 65536 record bytes" (bench : @bench.T) {
  let times = Array::makei(4096, index => index.to_double())
  let values = Array::makei(4096, index => @cc.Real(index.to_double() * 0.5))
  let column : @writer.Column = {
    name: "speed",
    unit: "m/s",
    dtype: 4,
    width: 64,
    values,
    scale: Identity,
  }
  let file = try! @writer.write([
    { name: "bench", timestamps: times, columns: [column], },
  ])
  bench.bench(() => bench.keep(try! @moonmdf4.parse(file)))
}

///|
test "DZ dynamic inflate and transpose 65536 bytes" (bench : @bench.T) {
  let stream = try! @hex.decode(
    "789cedc7c901c010000030a56e65ff6d3b88e497f0c4f4e6525b1f737dfb04777777777777777777777777777777777777777777777777777777777777777777777777777777777777777777777777777777777777777777777777777777777777777777777777777777777777777777777777777777777777777777777777777777777777777777777777777777777777777777777777777777777777bff23fc249806a",
  )
  bench.bench(() => {
    let data = try! @compress.inflate(stream, 65536)
    bench.keep(try! @compress.transpose(data, 16, undo=true))
  })
}

///|
test "CC linear 65536 conversions" (bench : @bench.T) {
  let rule = try! @cc.rule(1, [-4.0, 0.125])
  bench.bench(() => {
    let mut total = 0.0
    for index in 0..<65536 {
      if (try! rule.apply(Real(index.to_double()))) is Real(value) {
        total += value
      }
    }
    bench.keep(total)
  })
}
