///|
test "Identity and explicit CID maps are bounded and malformed fonts fail" {
  assert_eq(cid_gid(None, 42), 42)
  assert_eq(cid_gid(Some(b"\x00\x00\x12\x34"), 1), 0x1234)
  assert_eq(cid_gid(Some(b"\x00\x00\x12"), 1), -1)
  assert_eq(cid_gid(None, 65536), -1)
  assert_true(
    (Some(truetype_read(b"\x00\x01\x00\x00")) catch { _ => None }) is None,
  )
}
