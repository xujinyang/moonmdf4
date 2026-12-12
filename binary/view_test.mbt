///|
test "signed boundaries, endianness and the ninth byte" {
  let input : @binary.View = {
    data: b"\x01\x23\x45\x67\x89\xab\xcd\xef\xfe",
    base: 100L,
    tag: "CN",
  }
  assert_eq(input.field(0, 4, 12, big=true), 0x12UL)
  assert_eq(input.field(0, 4, 12, big=false), 0x230UL)
  assert_eq(input.field(0, 4, 64, big=false), 0xeefcdab896745230UL)
  assert_eq(input.field(0, 4, 64, big=true), 0x123456789abcdeffUL)
  let result = Ok(input.word(8, 2)) catch { err => Err(err) }
  guard result is Err(@binary.Fault(108L, "CN", _)) else { fail("bounds") }
}

///|
test "three Unicode paths and Latin-1" {
  assert_eq(@binary.text(b"\xe9\x00", 6, 0L), "é")
  assert_eq(@binary.text(b"\xc3\xa9", 7, 0L), "é")
  assert_eq(@binary.text(b"\xe9\x00", 8, 0L), "é")
  assert_eq(@binary.text(b"\x00\xe9", 9, 0L), "é")
}
