///|
fn read_bytes(path : String, limit : Int32) -> FixedArray[Byte] {
  @host.read_bytes(path, limit)
}

///|
fn sha256(bytes : FixedArray[Byte]) -> String {
  @host.sha256(bytes)
}

///|
fn write_copy(path : String, bytes : FixedArray[Byte]) -> Unit {
  @host.write_copy(
    path, bytes, "Written copy readback differs from verified bytes",
  )
}

///|
fn report_error(message : String) -> Unit {
  @host.report_error(message)
}

///|
fn limits() -> @opc.ArchivePolicy {
  {
    ..@opc.ArchivePolicy::default(),
    max_compressed_input_bytes: 8_388_608,
    max_entry_compressed_bytes: 8_388_608,
    max_entry_uncompressed_bytes: 8_388_608,
    max_total_uncompressed_bytes: 16_777_216,
  }
}

///|
fn warnings() -> Array[String] {
  [
    "Only direct a:r/a:t runs in ordinary slide text shapes and groups are selectable. Tables, notes, fields, masters, layouts and wrapped content are omitted; hidden slides are included and marked.",
    "Target IDs belong to the exact source SHA-256 and must be inspected again after any source change.",
    "Copy verification checks supported scene and package payloads, not Office layout fidelity, print readiness, delivery or acceptance.",
  ]
}

///|
fn run() -> Unit raise {
  let args = @env.args()
  guard (args.length() == 4 && args[2] == "inspect") ||
    (args.length() == 6 && args[2] == "apply") else {
    fail(
      "usage: node pptx-edit.js inspect SOURCE.pptx | apply SOURCE.pptx REQUEST.json FRESH_COPY.pptx",
    )
  }
  let source = read_bytes(args[3], 8_388_608)
  let digest = sha256(source)
  let session = @moonleaf.open_session_with_policy(
    "source.pptx",
    source,
    limits(),
  )
  if args[2] == "inspect" {
    let targets = session
      .pptx_text_targets()
      .map(target => {
        let item = target.to_json()
        item
      })
    let report : Json = {
      "schema": "moonleaf.pptx-text-targets.v1",
      "source_sha256": digest,
      "targets": targets,
      "warnings": warnings(),
      "diagnostics": session
      .diagnostics()
      .map(d => {
        let item : Json = {
          "code": d.code,
          "message": d.message,
          "part": d.part,
        }
        item
      }),
    }
    println(report.stringify())
    return
  }
  let request_text = @utf8.decode(
    Bytes::from_array(read_bytes(args[4], 65_536)),
  )
  let request = @json.parse(request_text)
  guard request is Object(fields) &&
    fields.length() == 5 &&
    request
    is {
      "version": Number(1, ..),
      "source_sha256": String(expected_digest),
      "target": String(id),
      "expected": String(expected),
      "replacement": String(replacement),
      ..
    } else {
    fail(
      "request requires exactly version:1, source_sha256, target, expected and replacement",
    )
  }
  if expected_digest != digest {
    fail("source SHA-256 differs from inspected source; inspect again")
  }
  let changed = session.set_pptx_target_text(id, expected, replacement)
  let copy = changed.save_as_copy()
  let bytes = copy.bytes()
  // Reopen the exact emitted bytes and inspect the chosen target, in addition to
  // DocumentSession's supported-scene and all-package-payload verification.
  let reopened = @moonleaf.open_session_with_policy(
    "copy.pptx",
    bytes,
    limits(),
  )
  let matches = reopened.pptx_text_targets().filter(target => target.id == id)
  guard matches is [target] && target.text == replacement else {
    fail("chosen text target changed during copy reopen")
  }
  write_copy(args[5], bytes)
  let report : Json = {
    "schema": "moonleaf.pptx-text-copy.v1",
    "source_sha256": digest,
    "copy_sha256": sha256(bytes),
    "target": id,
    "before": expected,
    "after": replacement,
    "changed": expected != replacement,
    "reopened": true,
    "readback_equal": true,
    "warnings": warnings(),
    "diagnostics": reopened
    .diagnostics()
    .map(d => {
      let item : Json = { "code": d.code, "message": d.message, "part": d.part }
      item
    }),
  }
  println(report.stringify())
}

///|
fn main {
  run() catch {
    error => report_error("MoonLeaf targeted PPTX edit failed: \{Repr(error)}")
  }
}
