# MoonMDF4 — executable examples

An offline MDF 4.10/4.20 subset. The library runs on Native, Wasm-GC and JS;
the filesystem CLI is Native-only. See README.md and docs/conformance.md for limits.

## Write measurements, then sample a channel

```mbt check
///|
test "physical voltage in a transposed DZ" {
  let voltage : @writer.Column = {
    name: "pack_voltage",
    unit: "V",
    dtype: 0,
    width: 16,
    scale: Linear(0.1, 0.0),
    values: [Unsigned(3700UL), Unsigned(3720UL)],
  }
  let file = @writer.write(
    [{ name: "BMS", timestamps: [0.0, 0.5], columns: [voltage], }],
    storage=Transposed,
  )
  let read = @moonmdf4.memory(file)
  let meta = @moonmdf4.index(file.length().to_int64(), read)
  let plan = meta.plan("pack_voltage", start=1, count=1)
  let parts = plan.ranges().map(part => read(part.offset, part.length))
  let samples = plan.decode(parts)
  assert_true(samples[0].raw == @cc.Unsigned(3720UL))
  assert_true(samples[0].physical == @cc.Real(372.0))
  assert_false(samples[0].invalid)
}
```

## Inspect a conversion without a file

```mbt check
///|
test "resolve an enumerated state" {
  let rule = @cc.rule(7, [1.0], refs=[Literal("ready"), Literal("idle")])
  assert_true(rule.apply(Unsigned(1UL)) == Text("ready"))
  assert_true(rule.apply(Unsigned(9UL)) == Text("idle"))
}
```

## Handle a malformed header

```mbt check
///|
test "reject truncated ID" {
  let rejected = try {
    ignore(@moonmdf4.parse(b"MDF"))
    false
  } catch {
    @bin.Fault(0L, "ID", _) => true
    _ => false
  }
  assert_true(rejected)
}
```
