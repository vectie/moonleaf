///|
const LIMIT : Int32 = 8388608

///|
fn digest(data : Bytes) -> String {
  @crypto.bytes_to_hex_string(@crypto.sha256(data))
}

///|
fn encode(value : Json) -> Bytes raise {
  let bytes = @utf8.encode(value.stringify(escape_slash=false, indent=2) + "\n")
  guard bytes.length() <= LIMIT else { fail("JSON document exceeds 8 MiB") }
  bytes
}

///|
fn message(bytes : Bytes) -> Json raise {
  @json.parse(@utf8.decode(bytes), reject_duplicate_keys=true)
}

///|
fn get(doc : Json, field : String) -> Json raise {
  guard doc is Object(fields) && fields.get(field) is Some(value) else {
    fail("missing required field " + field)
  }
  value
}

///|
fn text(doc : Json, key : String) -> String raise {
  guard get(doc, key) is String(value) else { fail("expected text in " + key) }
  value
}

///|
fn fields(doc : Json, count : Int32) -> Unit raise {
  guard doc is Object(map) && map.length() == count else {
    fail("missing or unexpected fields")
  }
}

///|
async fn read(path : String) -> Bytes {
  guard @fs.kind(path, follow_symlink=false) is Regular else {
    fail("expected a regular file")
  }
  let file = @fs.open(path, mode=ReadOnly)
  defer file.close()
  let size = file.size()
  guard file.kind() is Regular && size >= 0L && size <= 8388608L else {
    fail("expected a regular file up to 8 MiB")
  }
  let bytes = file.read_exactly_at(size.to_int(), position=0L)
  guard file.size() == size else { fail("file changed during read") }
  bytes
}

///|
async fn write_new(path : String, data : Bytes) -> Unit {
  guard data.length() <= LIMIT else { fail("output exceeds 8 MiB") }
  @fs.write_file(path, data, create_mode=CreateNew, permission=0o600, sync=Full)
}

///|
async fn workspace(path : String) -> Unit {
  @fs.mkdir(path, permission=0o700, allow_exist=false)
}

///|
async fn stable(path : String, original : Bytes) -> Unit {
  guard read(path) == original else { fail("source changed during review") }
}

///|
fn delimiter(fmt : String) -> Char raise {
  match fmt {
    "csv" => ','
    "tsv" => '\t'
    _ => fail("expected csv or tsv")
  }
}

///|
fn format(doc : Json) -> String raise {
  let fmt = text(doc, "input_format")
  ignore(delimiter(fmt))
  fmt
}

///|
fn parse(data : Bytes, fmt : String) -> Array[Array[String]] raise {
  let input = @utf8.decode(data)
  guard data.length() <= LIMIT && input.length() <= 2097152 else {
    fail("table too large")
  }
  let rows = @csv.parse(input, delimiter=delimiter(fmt)).rows
  guard !rows.is_empty() &&
    rows.length() <= 10000 &&
    !rows[0].is_empty() &&
    rows[0].length() <= 128 &&
    rows.length() * rows[0].length() <= 100000 &&
    rows[0].all(s => !s.is_empty()) &&
    Set(rows[0]).length() == rows[0].length() &&
    rows.all(row => row.length() == rows[0].length()) else {
    fail("expected distinct nonempty headers and a bounded rectangular table")
  }
  rows
}

///|
fn serialize(rows : Array[Array[String]], fmt : String) -> Bytes raise {
  let table : @csv.Table = { rows, delimiter: delimiter(fmt), }
  let bytes = @utf8.encode(table.serialize_quoted() + "\r\n")
  guard parse(bytes, fmt) == rows else { fail("table cannot be reopened") }
  bytes
}

///|
/// Independent readback of the exported quote-all, CRLF-terminated form.
fn readback(bytes : Bytes, fmt : String) -> Array[Array[String]] raise {
  let source = @utf8.decode(bytes)
  let sep = delimiter(fmt).to_int().to_uint16()
  let rows = []
  let mut row = []
  let mut i = 0
  while i < source.length() {
    guard source[i] == '"' else { fail("expected quoted field") }
    i += 1
    let value = StringBuilder()
    while true {
      let start = i
      while i < source.length() && source[i] != '"' {
        i += 1
      }
      guard i + 1 < source.length() else { fail("unterminated field") }
      value.write_string(source[start:i].to_owned())
      i += 1
      if source[i] != '"' {
        break
      }
      value.write_char('"')
      i += 1
    }
    row.push(value.to_string())
    if source[i] == sep {
      i += 1
    } else {
      guard i + 1 < source.length() &&
        source[i] == '\r' &&
        source[i + 1] == '\n' else {
        fail("expected CRLF record boundary")
      }
      i += 2
      rows.push(row)
      row = []
    }
  }
  guard row.is_empty() else { fail("incomplete final record") }
  rows
}

///|
async fn publish(
  source : String,
  raw : Bytes,
  dest : String,
  copy : Bytes,
  fmt : String,
) -> Unit {
  stable(source, raw)
  write_new(dest, copy)
  let data = read(dest)
  guard data == copy && readback(data, fmt) == parse(copy, fmt) else {
    fail("copy readback failed, destination retained unverified")
  }
  stable(source, raw)
}

///|
fn four(n : Int32) -> String {
  let raw = n.to_string()
  "0".repeat(4 - raw.length()) + raw
}

///|
fn names(
  value : Json,
  maximum : Int32,
  empty~ : Bool = false,
) -> Array[String] raise {
  let keys : Array[String] = @json.from_json(value)
  guard (empty || !keys.is_empty()) &&
    keys.length() <= maximum &&
    keys.all(k => !k.is_empty() && k.length() <= 4096) &&
    Set(keys).length() == keys.length() else {
    fail("invalid or repeated column name")
  }
  keys
}

///|
fn positions(
  header : Array[String],
  names : Array[String],
) -> Array[Int32] raise {
  names.map(name => {
    guard header.search(name) is Some(i) else { fail("missing column") }
    i
  })
}

///|
fn key(values : Array[String]) -> String raise {
  guard values.all(v => !v.is_empty() && v.length() <= 4096) else {
    fail("invalid row key")
  }
  Json(values).stringify(escape_slash=false)
}

///|
fn index(
  rows : Array[Array[String]],
  keys : Array[String],
) -> Map[String, Array[String]] raise {
  let cols = positions(rows[0], keys)
  let result = Map([])
  for row in rows[1:] {
    let id = key(cols.map(i => row[i]))
    guard !result.contains(id) else { fail("duplicate stable row key") }
    result[id] = row
  }
  result
}
