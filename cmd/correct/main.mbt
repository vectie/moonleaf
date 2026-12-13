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
  guard args.length() == 7 &&
    ["csv", "tsv", "json", "jsonl"].contains(args[2]) &&
    args[3] != "-" &&
    args[4] != "-" &&
    ["copy", "report"].contains(args[5]) &&
    ["csv", "json", "xlsx"].contains(args[6]) else {
    fail(
      "usage: node correct.js csv|tsv|json|jsonl SOURCE RECIPE copy|report csv|json|xlsx",
    )
  }
  let recipe = @jsontable.parse_correction_recipe(read_utf8(args[4]))
  let input = read_utf8(args[3])
  if input.length() > 4_000_000 {
    fail("Input exceeds 4000000 UTF-16 units")
  }
  let table = match args[2] {
    "csv" => @jsontable.parse_delimited(input)
    "tsv" => @jsontable.parse_delimited(input, delimiter='\t')
    "jsonl" => @jsontable.parse(input, jsonl=true)
    _ => @jsontable.parse(input)
  }
  let result = table.correct(recipe)
  let output = if args[5] == "copy" { result.table } else { result.report }
  // Complete all validation and serialization before writing dataset bytes.
  match args[6] {
    "xlsx" => write_bytes(output.export_xlsx())
    "csv" => println(output.export_csv().trim_end(chars="\r\n"))
    _ => println(output.export_json(omit_empty=true))
  }
}

///|
fn main {
  run() catch {
    error => report_error("MoonLeaf correction failed: \{Repr(error)}")
  }
}
