///|
// Synchronous Node host for generated MoonBit CLIs. Keep the file descriptor
// checked by fstat through the bounded read, including the extra-byte probe.
fn fs() -> @js.Value {
  @js.require("node:fs")
}

///|
fn[T] value(x : T) -> @js.Value {
  @js.Value::cast_from(x)
}

///|
pub fn diagnostic(message : String) -> Unit {
  let console : @js.Value = @js.globalThis.get_with_string("console")
  invoke(console, "error", [message])
}

///|
pub fn report_error(message : String) -> Unit {
  diagnostic(message)
  let process : @js.Value = @js.globalThis.get_with_string("process")
  process.set_with_string("exitCode", 1)
}

///|
fn[T] stop(message : String) -> T {
  diagnostic(message)
  @env.exit(1)
}

///|
fn decode(raw : Bytes) -> String {
  @utf8.decode(raw, ignore_bom=true) catch {
    _ => stop("TypeError: The encoded data was not valid for encoding utf-8")
  }
}

///|
fn read_limited(fd : Int32, limit : Int32, over : String) -> Bytes {
  let size = limit + 1
  let bytes = Bytes::make(size, b'\x00')
  let mut offset = 0
  while offset < size {
    let n : Int32 = invoke(fs(), "readSync", [
      value(fd),
      value(bytes),
      value(offset),
      value((size - offset).min(65536)),
    ])
    if n == 0 {
      break
    }
    offset += n
  }
  guard offset <= limit else { stop("Error: " + over) }
  bytes[:offset].to_owned()
}

///|
fn close(fd : Int32) -> Unit {
  invoke(fs(), "closeSync", [fd])
}

///|
fn file(path : String, limit : Int32, reason : String, over : String) -> Bytes {
  let constants : @js.Value = fs().get_with_string("constants")
  let rdonly : Int32 = constants.get_with_string("O_RDONLY")
  let nonblock : Int32 = constants.get_with_string("O_NONBLOCK")
  let fd : Int32 = invoke(fs(), "openSync", [
    value(path),
    value(rdonly | nonblock),
  ])
  defer close(fd)
  let stat : @js.Value = invoke(fs(), "fstatSync", [fd])
  let is_file : Bool = invoke(stat, "isFile", ([] : FixedArray[Int32]))
  let size : Double = stat.get_with_string("size")
  guard is_file && size <= limit.to_double() else { stop("Error: " + reason) }
  read_limited(fd, size.to_int(), over)
}

///|
pub fn read_bytes(path : String, limit : Int32) -> FixedArray[Byte] {
  file(
    path, limit, "Expected a bounded regular file", "Input exceeds byte limit",
  ).to_fixedarray()
}

///|
pub fn read_dataset(path : String, limit : Int32) -> FixedArray[Byte] {
  file(path, limit, "Expected bounded regular file", "Input exceeds byte limit").to_fixedarray()
}

///|
pub fn workbook(path : String) -> FixedArray[Byte] {
  file(
    path, 8388608, "Expected a regular XLSX file of at most 8 MiB", "Input exceeds 8 MiB",
  ).to_fixedarray()
}

///|
fn regular(path : String) -> Bytes {
  file(
    path, 8388608, "Expected a regular file no larger than 8 MiB", "File exceeds 8 MiB",
  )
}

///|
pub fn read_file(path : String) -> FixedArray[Byte] {
  regular(path).to_fixedarray()
}

///|
pub fn read_utf8(path : String) -> String {
  decode(regular(path))
}

///|
pub fn query_file(path : String) -> String {
  decode(file(path, 8388608, "Input exceeds 8 MiB", "Input exceeds 8 MiB"))
}

///|
pub fn xml_input(path : String, limit : Int32) -> String {
  let fd = if path == "-" { 0 } else { invoke(fs(), "openSync", [path, "r"]) }
  defer (if fd != 0 { close(fd) })
  decode(read_limited(fd, limit, "UTF-8 input exceeds byte limit"))
}

///|
fn raw(path : String) -> Bytes {
  invoke(fs(), "readFileSync", [path])
}

///|
pub fn read_whole_file(path : String) -> FixedArray[Byte] {
  raw(path).to_fixedarray()
}

///|
pub fn text_file(path : String) -> String {
  decode(raw(path))
}

///|
pub fn text_input(path : String) -> String {
  if path == "-" {
    decode(invoke(fs(), "readFileSync", [0]))
  } else {
    text_file(path)
  }
}

///|
pub fn read_stdin() -> String {
  invoke(fs(), "readFileSync", [value(0), value("utf8")])
}

///|
pub fn read_spec(path : String) -> String {
  invoke(fs(), "readFileSync", [path, "utf8"])
}

///|
pub fn source_uri(path : String) -> String {
  let real : String = invoke(fs(), "realpathSync", [path])
  let uri : @js.Value = invoke(@js.require("node:url"), "pathToFileURL", [real])
  uri.get_with_string("href")
}

///|
pub fn sha256(data : FixedArray[Byte]) -> String {
  @crypto.bytes_to_hex_string(@crypto.sha256(Bytes::from_array(data)))
}

///|
pub fn write_bytes(bytes : FixedArray[Byte]) -> Unit {
  invoke(fs(), "writeFileSync", [value(1), value(Bytes::from_array(bytes))])
}

///|
pub fn write_file(path : String, bytes : FixedArray[Byte]) -> Unit {
  let options = @js.Object::new()
  options["flag"] = "wx"
  options["mode"] = 0o600
  invoke(fs(), "writeFileSync", [
    value(path),
    value(Bytes::from_array(bytes)),
    options.to_value(),
  ])
}

///|
pub fn write_copy(
  path : String,
  bytes : FixedArray[Byte],
  message : String,
) -> Unit {
  write_file(path, bytes)
  guard raw(path) == Bytes::from_array(bytes) else { stop("Error: " + message) }
}

///|
// The JS ABI represents MoonBit Array as a growable container. Reflect.apply
// requires a genuine array-like argument list, supplied here as FixedArray.
extern "js" fn reflect_apply(
  callable : @js.Value,
  receiver : @js.Value,
  args : @js.Value,
) -> @js.Value = "Reflect.apply"

///|
fn[A, R] invoke(receiver : @js.Value, key : String, args : FixedArray[A]) -> R {
  reflect_apply(receiver.get_with_string(key), receiver, value(args)).cast()
}
