///|
#derive(FromJson)
priv struct Journey {
  label : String
  tool : String
  argv : Array[String]
  paths : Array[String]
  before : Array[String]
  after : Array[String]
  stdin : String
  status : Int32
  stdout : String
  size : Int32
  stderr : String
  fault : Bool
}

///|
fn safe_name(name : String) -> Unit raise {
  guard !name.is_empty() &&
    name != "." &&
    name != ".." &&
    !name.contains("/") &&
    !name.contains("\\") &&
    !name.contains("\u0000") else {
    fail("expected a filename")
  }
}

///|
async fn inputs() -> Map[String, Bytes] {
  let data = @fs.read_file("tests/journeys/inputs.zip").binary()
  guard hash(data) ==
    "ead9305262bb179c91ec07fa2467cbe436c41509443dc72509dd35fb823f5beb" else {
    fail("fixture archive changed")
  }
  let inputs = { "": b"" }
  let items = @fzip.unzip_sync(data.to_fixedarray(), opts={
    verify_checksum: true,
  }) catch {
    FzipError(message~, ..) => fail(message)
  }
  for item in items {
    let (name, raw) = item
    let bytes = Bytes::from_array(raw[:])
    guard name == hash(bytes) && !inputs.contains(name) else {
      fail("fixture hash or duplicate: " + name)
    }
    inputs[name] = bytes
  }
  inputs
}

///|
fn input(inputs : Map[String, Bytes], key : String) -> Bytes raise {
  guard inputs.get(key) is Some(value) else { fail("missing input " + key) }
  value
}

///|
async fn build_paths(
  journey : Journey,
  dir : String,
  inputs : Map[String, Bytes],
) -> Array[String] {
  @fs.mkdir(dir, permission=0o700, allow_exist=false)
  let paths : Array[String] = []
  guard journey.before.length() == journey.paths.length() &&
    journey.paths.length() == journey.after.length() else {
    fail("invalid paths")
  }
  for i, name in journey.paths {
    safe_name(name)
    let parent = dir + "/" + i.to_string()
    if journey.before[i] == "missing-parent" {
      paths.push(parent + "/" + name)
      continue
    }
    @fs.mkdir(parent, permission=0o700, allow_exist=false)
    let path = parent + "/" + name
    let kind = journey.before[i]
    match kind {
      "missing" => ()
      "directory" => @fs.mkdir(path, allow_exist=false)
      "link" => @fs.symlink(target=paths[0], path)
      "dangling" => @fs.symlink(target=parent + "/missing", path)
      _ => {
        guard kind.has_prefix("file:") else { fail("invalid fixture kind") }
        if name.has_prefix("hardlink.") {
          guard i > 0 && journey.before[0] == kind else { fail("invalid link") }
          @shell.Cmd("ln", [paths[0], path]).run()
        } else {
          let bytes = input(inputs, kind[5:].to_owned())
          @fs.write_file(path, bytes, create_mode=CreateNew, permission=0o600)
        }
      }
    }
    paths.push(path)
  }
  paths
}

///|
async fn run(
  journey : Journey,
  dir : String,
  root : String,
  inputs : Map[String, Bytes],
) -> Unit {
  guard journey.tool
    is ("correct"
    | "docx-edit"
    | "docx-table"
    | "fixed-width"
    | "json-lines"
    | "json_records"
    | "markdown-tables"
    | "pivot"
    | "pptx-edit"
    | "pptx-outline"
    | "pptx-table"
    | "preview"
    | "query"
    | "summarize"
    | "typed-import"
    | "unpivot"
    | "xlsx-compare"
    | "xlsx-edit"
    | "xlsx-named-table"
    | "xlsx-table"
    | "xml_records") else {
    fail("unknown command")
  }
  let paths = build_paths(journey, dir, inputs)
  let program = if journey.fault {
    guard journey.tool == "xlsx-edit" else { fail("unexpected fault") }
    root + "/tests/journeys/readback_fault/readback_fault.js"
  } else {
    root + "/cmd/" + journey.tool + "/" + journey.tool + ".js"
  }
  let args = [program]
  for arg in journey.argv {
    if arg.has_prefix("@") {
      let index = @string.parse_int(arg[1:])
      guard index >= 0 && index < paths.length() else {
        fail("path index out of bounds")
      }
      args.push(paths[index])
    } else {
      safe_name(arg)
      args.push(arg)
    }
  }
  let cmd = @shell.Cmd("node", args, stdin=Binary(input(inputs, journey.stdin)))
  let result = cmd.output(max_output_bytes=50000000, timeout_ms=20000)
  let err = diagnostic(
    @utf8.decode(normalize(@utf8.encode(result.stderr()), paths)),
  )
  let mut stdout = normalize(result.stdout_bytes(), paths)
  for i, path in paths {
    let actual = entry(path, paths)
    guard actual == journey.after[i] else {
      fail("post-state differs for " + journey.paths[i] + ": " + actual)
    }
  }
  if journey.tool == "pptx-outline" &&
    result.exit_code() == 0 &&
    paths.length() > 1 {
    let target = @fs.read_file(paths[1]).binary()
    let expected = hash(target)
    let text = @utf8.decode(stdout)
    guard @json.parse(text) is { "output_sha256": String(actual), .. } &&
      expected == actual else {
      fail("incorrect reported digest")
    }
    stdout = @utf8.encode(
      text.replace(old=expected, new=hash(normalize(target, paths))),
    )
  }
  guard result.exit_code() == journey.status && err == journey.stderr else {
    fail("unexpected result " + result.exit_code().to_string() + " " + err)
  }
  guard stdout.length() == journey.size && hash(stdout) == journey.stdout else {
    fail("stdout differs " + hash(stdout))
  }
}

///|
async fn main {
  let args = @env.args()
  if args is [_, "--fixtures", dest] {
    return restore(dest, inputs())
  }
  guard args.length() == 3 || args.length() == 4 else {
    fail("BUILD_ROOT NEW_EVIDENCE_DIR [SUITE]")
  }
  let build = args[1] + "/js/debug/build"
  let root = if @fs.exists(build + "/vectie/moonleaf/cmd") {
    build + "/vectie/moonleaf"
  } else {
    build
  }
  let dest = args[2]
  guard dest.has_prefix("/") else { fail("use an absolute evidence directory") }
  @fs.mkdir(dest, permission=0o700, allow_exist=false)
  let fixtures = inputs()
  let cases = "tests/journeys/cases"
  let mut total = 0
  let mut failed = 0
  for name in @fs.readdir(cases, sort=true) {
    if !name.has_suffix(".jsonl") {
      continue
    }
    let suite = name[:name.length() - 6].to_owned()
    if args.length() == 4 && args[3] != suite {
      continue
    }
    safe_name(suite)
    let dir = dest + "/" + suite
    @fs.mkdir(dir, permission=0o700, allow_exist=false)
    let mut count = 0
    for row in @fs.read_file(cases + "/" + name).text().split("\n") {
      if row.is_empty() {
        continue
      }
      let journey : Journey = @json.from_json(
        @json.parse(row, reject_duplicate_keys=true),
      )
      count += 1
      run(journey, dir + "/" + count.to_string(), root, fixtures) catch {
        err => {
          failed += 1
          println(suite + " " + journey.label + " FAILED " + err.to_string())
        }
      }
    }
    println(suite + " " + count.to_string() + " cases")
    total += count
  }
  guard total > 0 && failed == 0 && (args.length() == 4 || total == 533) else {
    fail("\{failed} failures in \{total} cases")
  }
  println("\{total} journeys passed")
}
