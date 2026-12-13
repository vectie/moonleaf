///|
fn hash(bytes : Bytes) -> String {
  @crypto.bytes_to_hex_string(@crypto.sha256(bytes))
}

///|
fn normalize(data : Bytes, paths : Array[String]) -> Bytes {
  let mut v = @utf8.decode(data) catch { _ => return data }
  for i, p in paths {
    let url = @percent.encode(p)
      .replace_all(old="%2F", new="/")
      .replace_all(old="%28", new="(")
      .replace_all(old="%29", new=")")
    v = v
      .replace_all(old=url, new="{{\{i}}}")
      .replace_all(old=p, new="{{\{i}}}")
  }
  @utf8.encode(v)
}

///|
async fn entry(path : String, paths : Array[String]) -> String {
  let kind = @fs.kind(path, follow_symlink=false) catch {
    @os_error.OSError(_) as e if e.is_ENOENT() => return "missing"
    e => raise e
  }
  match kind {
    Directory => "directory"
    SymLink => if @fs.exists(path) { "link" } else { "dangling" }
    Regular => {
      let bytes = @fs.read_file(path).binary()
      "file:" + hash(normalize(bytes, paths))
    }
    _ => fail("unexpected path type")
  }
}

///|
fn diagnostic(err : String) -> String {
  for line in err.split("\n") {
    if line.has_prefix("Error:") ||
      line.has_prefix("TypeError:") ||
      line.has_prefix("RangeError:") {
      return line.to_owned()
    }
  }
  if err.split("@vectie/moonleaf FAILED: ").to_array() is [_, tail] {
    return tail.to_owned()
  }
  err
}
