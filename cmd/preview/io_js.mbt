///|
/// Node adapter for MoonLeaf's neutral spreadsheet scene.
fn read_file(path : String) -> FixedArray[Byte] {
  @host.read_whole_file(path)
}

///|
fn write_file(path : String, bytes : FixedArray[Byte]) -> Unit {
  @host.write_file(path, bytes)
}

///|
fn read_stdin() -> String {
  @host.read_stdin()
}

///|
fn report_error(message : String) -> Unit {
  @host.diagnostic(message)
}

///|
fn cli_args() -> Array[String] {
  @env.args()
}
