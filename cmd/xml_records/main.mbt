///|
/// Reads a bounded UTF-8 stream before calling the pure XML adapter. A fatal
/// decoder rejects malformed bytes rather than silently inserting replacements.
fn read_utf8(path : String, limit : Int32) -> String {
  @host.xml_input(path, limit)
}

///|
fn write_bytes(bytes : FixedArray[Byte]) -> Unit {
  @host.write_bytes(bytes)
}

///|
fn report_error(message : String) -> Unit {
  @host.report_error(message)
}

///|
fn run() -> Unit raise {
  let args = @env.args()
  guard args.length() == 4 && ["csv", "json", "xlsx"].contains(args[3]) else {
    fail(
      "usage: node xml_records.js MAPPING.json csv|json|xlsx < INPUT.xml > COPY",
    )
  }
  let spec = @jsontable.parse_xml_spec(read_utf8(args[2], 262144))
  let table = @jsontable.parse_xml_records(read_utf8("-", 4000000), spec)
  // Export succeeds in memory before any data is emitted to stdout.
  match args[3] {
    "xlsx" => write_bytes(table.export_xlsx())
    "csv" => println(table.export_csv().trim_end(chars="\r\n"))
    _ => println(table.export_json(omit_empty=true))
  }
}

///|
fn main {
  run() catch {
    error => report_error("MoonLeaf XML intake failed: \{Repr(error)}")
  }
}
