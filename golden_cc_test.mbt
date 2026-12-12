///|
test "CC 0 input -1" {
  conversion_case(0, -1, Signed(-1L))
}

///|
test "CC 0 input 0" {
  conversion_case(0, 0, Signed(0L))
}

///|
test "CC 0 input 2" {
  conversion_case(0, 2, Signed(2L))
}

///|
test "CC 0 input 5" {
  conversion_case(0, 5, Signed(5L))
}

///|
test "CC 1 input -1" {
  conversion_case(1, -1, Real(-1.0))
}

///|
test "CC 1 input 0" {
  conversion_case(1, 0, Real(1.0))
}

///|
test "CC 1 input 2" {
  conversion_case(1, 2, Real(5.0))
}

///|
test "CC 1 input 5" {
  conversion_case(1, 5, Real(11.0))
}

///|
test "CC 2 input -1" {
  conversion_case(2, -1, Real(1.0))
}

///|
test "CC 2 input 0" {
  conversion_case(2, 0, Real(0.0))
}

///|
test "CC 2 input 2" {
  conversion_case(2, 2, Real(4.0))
}

///|
test "CC 2 input 5" {
  conversion_case(2, 5, Real(25.0))
}

///|
test "CC 4 input -1" {
  conversion_case(4, -1, Real(2.0))
}

///|
test "CC 4 input 0" {
  conversion_case(4, 0, Real(2.0))
}

///|
test "CC 4 input 2" {
  conversion_case(4, 2, Real(6.0))
}

///|
test "CC 4 input 5" {
  conversion_case(4, 5, Real(10.0))
}

///|
test "CC 5 input -1" {
  conversion_case(5, -1, Real(2.0))
}

///|
test "CC 5 input 0" {
  conversion_case(5, 0, Real(2.0))
}

///|
test "CC 5 input 2" {
  conversion_case(5, 2, Real(2.0))
}

///|
test "CC 5 input 5" {
  conversion_case(5, 5, Real(10.0))
}

///|
test "CC 6 input -1" {
  conversion_case(6, -1, Real(-7.0))
}

///|
test "CC 6 input 0" {
  conversion_case(6, 0, Real(9.0))
}

///|
test "CC 6 input 2" {
  conversion_case(6, 2, Real(9.0))
}

///|
test "CC 6 input 5" {
  conversion_case(6, 5, Real(-7.0))
}

///|
test "CC 7 input -1" {
  conversion_case(7, -1, Text("?"))
}

///|
test "CC 7 input 0" {
  conversion_case(7, 0, Text("zero"))
}

///|
test "CC 7 input 2" {
  conversion_case(7, 2, Text("two"))
}

///|
test "CC 7 input 5" {
  conversion_case(7, 5, Text("?"))
}

///|
test "CC 8 input -1" {
  conversion_case(8, -1, Text("?"))
}

///|
test "CC 8 input 0" {
  conversion_case(8, 0, Text("low"))
}

///|
test "CC 8 input 2" {
  conversion_case(8, 2, Text("low"))
}

///|
test "CC 8 input 5" {
  conversion_case(8, 5, Text("?"))
}

///|
test "CC 9 input -1" {
  conversion_case(9, -1, Real(-1.0))
}

///|
test "CC 9 input 0" {
  conversion_case(9, 0, Real(0.0))
}

///|
test "CC 9 input 2" {
  conversion_case(9, 2, Real(2.0))
}

///|
test "CC 9 input 5" {
  conversion_case(9, 5, Real(-1.0))
}

///|
test "CC 10 input -1" {
  conversion_case(10, -1, Text("?"))
}

///|
test "CC 10 input 0" {
  conversion_case(10, 0, Text("zero"))
}

///|
test "CC 10 input 2" {
  conversion_case(10, 2, Text("two"))
}

///|
test "CC 10 input 5" {
  conversion_case(10, 5, Text("?"))
}

///|
test "CC 11 input -1" {
  conversion_case(11, -1, Text("A|B"))
}

///|
test "CC 11 input 0" {
  conversion_case(11, 0, Text(""))
}

///|
test "CC 11 input 2" {
  conversion_case(11, 2, Text("B"))
}

///|
test "CC 11 input 5" {
  conversion_case(11, 5, Text("A"))
}
