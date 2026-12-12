///|
test "fixed tree and overlapping matches" {
  let packed = @hex.decode(
    "789c33343236313533b7b0341c658c32461903c10000e40fba55",
  )
  assert_eq(@compress.inflate(packed, 900), b"123456789".repeat(100))
}

///|
test "stored blocks straddle 65535" {
  for size in [0, 1, 65535, 65536, 153321] {
    let data = Bytes::makei(size, fn(index) { index.to_byte() })
    assert_eq(@compress.inflate(@compress.store(data), size), data)
  }
}

///|
test "transpose keeps incomplete tail" {
  assert_eq(@compress.transpose(b"1234567", 3), b"1425367")
  assert_eq(@compress.transpose(b"1425367", 3, undo=true), b"1234567")
}
