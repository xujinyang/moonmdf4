///|
test "physical channels, tie behavior and default" {
  assert_true(@conversion.rule(1, [1.0, 0.5]).apply(Signed(-2L)) == Real(0.0))
  assert_true(
    @conversion.rule(2, [1.0, 0.0, 0.0, 0.0, 0.0, 2.0]).apply(Real(4.0)) ==
    Real(8.0),
  )
  let knots = [0.0, 5.0, 4.0, 9.0]
  assert_true(@conversion.rule(4, knots).apply(Real(2.0)) == Real(7.0))
  assert_true(@conversion.rule(5, knots).apply(Real(2.0)) == Real(5.0))
  let ranges = @conversion.rule(6, [1.0, 3.0, 4.0, 9.0])
  assert_true(ranges.apply(Real(3.0)) == Real(9.0))
  assert_true(ranges.apply(Unsigned(3UL)) == Real(4.0))
}

///|
test "text and nested masks" {
  let state = @conversion.rule(
    7,
    [1.0],
    refs=[Literal("on"), Literal("off")],
    name="relay",
  )
  let flags = @conversion.rule(11, [], refs=[Nested(state), Literal("hot")], masks=[
    1UL, 4UL,
  ])
  assert_true(flags.apply(Unsigned(5UL)) == Text("relay=on|hot"))
  assert_true(flags.apply(Unsigned(2UL)) == Text("relay=off"))
  assert_true(
    @conversion.rule(8, [0.0, 2.0], refs=[Nested(state), Literal("?")]).apply(
      Real(1.0),
    ) ==
    Text("on"),
  )
  assert_true(
    @conversion.rule(9, [3.0, 4.0], refs=[Literal("A")]).apply(Text("A")) ==
    Real(3.0),
  )
  assert_true(
    @conversion.rule(10, [], refs=[Literal("A"), Literal("a"), Literal("?")]).apply(
      Text("Z"),
    ) ==
    Text("?"),
  )
}
