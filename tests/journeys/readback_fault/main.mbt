///|
// Inject the same post-write corruption as the independent readback-failure
// suite. The shipping executable has no test switch or alternate reader.
fn main {
  @runner.run(read_copy=fn(path) {
    let data = Bytes::from_array(@host.read_whole_file(path)[:])
    (data + @utf8.encode("fault")).to_fixedarray()
  })
}
