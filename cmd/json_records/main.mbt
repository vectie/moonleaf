///|
fn read_utf8(path : String) -> String {
  @host.read_utf8(path)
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
  guard args.length() == 5 &&
    ["csv", "json", "xlsx"].contains(args[4]) &&
    args[2] != "-" &&
    args[3] != "-" else {
    fail(
      "usage: node json_records.js MAPPING.json INPUT.json csv|json|xlsx > FRESH_COPY",
    )
  }
  let spec = @jsontable.parse_json_record_spec(read_utf8(args[2]))
  let table = @jsontable.parse_json_records(read_utf8(args[3]), spec)
  match args[4] {
    "xlsx" => write_bytes(table.export_xlsx())
    "csv" => println(table.export_csv().trim_end(chars="\r\n"))
    _ => println(table.export_json(omit_empty=true))
  }
}

///|
fn main {
  run() catch {
    error => report_error("MoonLeaf JSON record intake failed: \{Repr(error)}")
  }
}
