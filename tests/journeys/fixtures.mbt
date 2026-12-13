///|
#derive(FromJson)
priv struct Fixture {
  path : String
  sha256 : String
  producer : String
}

///|
// The input bundle has the exact independently authored ZIPs. Repacking their
// parts produces a new MoonBit archive with the same payloads but potentially
// different compression, timestamps and archive hash.
async fn restore(dest : String, inputs : Map[String, Bytes]) -> Unit {
  let spec = @json.parse(
    @fs.read_file("kit/fixture-sources.v1.json").text(),
    reject_duplicate_keys=true,
  )
  guard spec is { "schema": "moonleaf.synthetic-ooxml.v1", "files": items, .. } else {
    fail("invalid kit manifest")
  }
  let docs : Array[Fixture] = @json.from_json(items)
  guard docs.length() == 10 else {
    fail("expected all ten retained Office files")
  }
  @fs.mkdir(dest, permission=0o700, allow_exist=false)
  let replacements : Map[String, String] = Map([])
  let dirs = Set([])
  for doc in docs {
    guard doc.path.split("/").to_array() is ["kit", folder, name] else {
      fail("invalid kit path")
    }
    safe_name(folder.to_owned())
    safe_name(name.to_owned())
    let dir = "kit/" + folder.to_owned()
    let out = dest + "/rebuilt/" + doc.path
    let original = dest + "/original/" + doc.path
    if !dirs.contains(dir) {
      dirs.insert(dir)
      for root in ["original", "rebuilt"] {
        @fs.mkdir(
          dest + "/" + root + "/" + dir,
          permission=0o700,
          recursive=true,
        )
      }
    }
    let source = input(inputs, doc.sha256)
    guard hash(source) == doc.sha256 else { fail("unexpected fixture bytes") }
    let entries = @fzip.unzip_sync(source.to_fixedarray(), opts={
      verify_checksum: true,
    })
    let data = Bytes::from_array(@fzip.zip_sync_checked(entries))
    @fs.write_file(original, source, permission=0o600, create_mode=CreateNew)
    @fs.write_file(out, data, permission=0o600, create_mode=CreateNew)
    let parts = @fzip.unzip_sync(@fs.read_file(out).binary().to_fixedarray(), opts={
      verify_checksum: true,
    })
    guard @fs.read_file(original).binary() == source && parts == entries else {
      fail("fixture failed readback " + doc.path)
    }
    replacements[doc.sha256] = hash(data)
    let result : Json = {
      "path": doc.path,
      "producer": doc.producer,
      "original_sha256": doc.sha256,
      "moonbit_repack_sha256": hash(data),
      "matched_parts": parts.length(),
    }
    println(result.stringify(escape_slash=false))
  }
  for dir in dirs {
    for name in @fs.readdir(dir) {
      if !name.has_suffix(".json") {
        continue
      }
      let path = dir + "/" + name
      let source = @fs.read_file(path).text()
      @fs.write_file(dest + "/original/" + path, source, create_mode=CreateNew)
      // Producer provenance belongs only to the historical bytes.
      if name == "PROVENANCE.json" {
        continue
      }
      let mut sidecar = source
      for old, fresh in replacements {
        sidecar = sidecar.replace_all(old~, new=fresh)
      }
      ignore(@json.parse(sidecar, reject_duplicate_keys=true))
      @fs.write_file(dest + "/rebuilt/" + path, sidecar, create_mode=CreateNew)
    }
  }
}
