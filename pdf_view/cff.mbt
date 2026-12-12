///|
/// Byte offsets use zero-based file coordinates. CFF INDEX entries are
/// one-based relative to the start of the object data.
priv struct FontCursor {
  data : Bytes
  mut pos : Int32
  end : Int32
}

///|
fn FontCursor::byte(self : FontCursor) -> Int32 raise {
  guard self.pos < self.end && self.pos >= 0 && self.pos < self.data.length() else {
    fail("Missing CFF byte")
  }
  let value = self.data[self.pos].to_int()
  self.pos += 1
  value
}

///|
fn FontCursor::read(self : FontCursor, n : Int32) -> Int32 raise {
  let mut result = 0
  for _ in 0..<n {
    result = (result << 8) | self.byte()
  }
  result
}

///|
fn FontCursor::index(self : FontCursor) -> Array[Int32] raise {
  let count = self.read(2)
  if count == 0 {
    return []
  }
  let size = self.byte()
  guard size >= 1 && size <= 4 else { fail("CFF offset width") }
  let base = self.pos + (count + 1) * size - 1
  let offsets = []
  let mut prev = 1
  for _ in 0..<=count {
    let delta = self.read(size)
    guard delta >= prev && delta <= self.end - base else {
      fail("CFF index bounds")
    }
    offsets.push(base + delta)
    prev = delta
  }
  self.pos = base + prev
  offsets
}

///|
fn FontCursor::number(self : FontCursor, byte : Int32) -> Int32 raise {
  if byte == 28 {
    return self.read(2) << 16 >> 16
  }
  if byte >= 32 && byte <= 246 {
    return byte - 139
  }
  if byte >= 247 && byte <= 250 {
    return (byte - 247) * 256 + self.byte() + 108
  }
  if byte >= 251 && byte <= 254 {
    return -(byte - 251) * 256 - self.byte() - 108
  }
  fail("Invalid CFF number")
}

///|
fn cff_dict(
  data : Bytes,
  start : Int32,
  end : Int32,
) -> Map[Int32, Array[Int32]] raise {
  let cursor : FontCursor = { data, pos: start, end, }
  let result : Map[Int32, Array[Int32]] = Map([])
  let mut args : Array[Int32] = []
  while cursor.pos < end {
    let byte = cursor.byte()
    guard args.length() < 64 else { fail("CFF dictionary size") }
    if byte <= 21 {
      let key = if byte == 12 { 1200 + cursor.byte() } else { byte }
      result[key] = args
      args = []
    } else if byte == 30 {
      // Real numbers only occur in metadata we do not consume as offsets.
      for ;; {
        let value = cursor.byte()
        if (value & 15) == 15 || value >> 4 == 15 {
          break
        }
      }
      args.push(-1)
    } else {
      args.push(if byte == 29 { cursor.read(4) } else { cursor.number(byte) })
    }
  }
  result
}

///|
priv struct CffFont {
  data : Bytes
  starts : Array[Int32]
  global : Array[Int32]
  locals : Array[Array[Int32]]
  fd : Array[Int32]
  codes : Map[Int32, Int32]
}

///|
fn cff_private(
  data : Bytes,
  dict : Map[Int32, Array[Int32]],
) -> Array[Int32] raise {
  guard dict.get(18) is Some([size, start]) else { return [] }
  guard start >= 0 &&
    start < data.length() &&
    size > 0 &&
    size <= data.length() - start else {
    fail("Invalid CFF private dictionary")
  }
  guard cff_dict(data, start, start + size).get(19) is Some([offset]) else {
    return []
  }
  let reader : FontCursor = { data, pos: start + offset, end: data.length(), }
  reader.index()
}

///|
fn cff_read(data : Bytes) -> CffFont raise {
  let c : FontCursor = { data, pos: 0, end: data.length(), }
  guard c.byte() == 1 else { fail("Not CFF1") }
  ignore(c.byte())
  c.pos = c.byte()
  ignore(c.index())
  guard c.index() is [start, end] else { fail("Expected one CFF dictionary") }
  let top = cff_dict(data, start, end)
  ignore(c.index())
  let global = c.index()
  guard top.get(17) is Some([offset]) else { fail("No CFF CharStrings") }
  c.pos = offset
  let starts = c.index()
  let count = starts.length() - 1
  guard count > 0 else { fail("Empty CFF") }
  let fd = Array::make(count, 0)
  let locals : Array[Array[Int32]] = []
  let cid = top.contains(1230)
  if cid {
    guard top.get(1236) is Some([fd_array]) &&
      top.get(1237) is Some([fd_select]) else {
      fail("Missing CFF font dictionaries")
    }
    c.pos = fd_array
    let indices = c.index()
    guard indices.length() <= 257 else { fail("CFF FDArray limit") }
    for i in 1..<indices.length() {
      locals.push(cff_private(data, cff_dict(data, indices[i - 1], indices[i])))
    }
    c.pos = fd_select
    match c.byte() {
      0 =>
        for i in 0..<count {
          fd[i] = c.byte()
        }
      3 => {
        let ranges = c.read(2)
        let mut prev = c.read(2)
        for _ in 0..<ranges {
          let value = c.byte()
          let bound = c.read(2)
          guard bound >= prev && bound <= count else {
            fail("Invalid FDSelect")
          }
          for i in prev..<bound {
            fd[i] = value
          }
          prev = bound
        }
        guard prev == count else { fail("Incomplete FDSelect") }
      }
      _ => fail("Unsupported CFF FDSelect")
    }
  } else {
    locals.push(cff_private(data, top))
  }
  let codes : Map[Int32, Int32] = Map([])
  if !cid && top.get(16) is Some([enc]) && enc > 1 {
    c.pos = enc
    let format = c.byte() & 127
    guard format < 2 else { fail("CFF encoding") }
    let ranges = c.byte()
    let mut gid = 1
    for _ in 0..<ranges {
      let code = c.byte()
      let extra = if format == 1 { c.byte() } else { 0 }
      for j in 0..<=extra {
        codes[code + j] = gid
        gid += 1
      }
    }
  } else if top.get(15) is Some([charset]) && charset > 2 {
    c.pos = charset
    let format = c.byte()
    guard format < 3 else { fail("CFF charset") }
    let mut gid = 1
    while gid < count {
      let first = c.read(2)
      let n = c.read(format)
      guard n < count - gid else { fail("CFF range bounds") }
      for j in 0..<=n {
        let id = first + j
        if cid {
          codes[id] = gid
        } else if id >= 1 && id <= 95 {
          codes[id + 31] = gid
        }
        gid += 1
      }
    }
  } else if !cid {
    for gid in 1..<count.min(96) {
      codes[gid + 31] = gid
    }
  }
  { data, starts, global, locals, fd, codes, }
}

///|
priv enum EmbeddedFont {
  Cubic(CffFont)
  Quadratic(TrueType)
}

///|
fn Paint::outline_id(
  self : Paint,
  id : Int32,
  code : Int32,
  gid : Int32,
) -> Int32 {
  let key = id.to_string() + ":" + code.to_string() + ":" + gid.to_string()
  if self.path_ids.get(key) is Some(index) {
    return index
  }
  if self.path_budget <= 0 || self.embedded.length() > 64 {
    return -1
  }
  if !self.embedded.contains(id) {
    self.embedded[id] = try {
      let bytes = self.doc.pdf_decode_stream(PdfIndirect(id)).stream_bytes()
      if bytes.length() > 8 * 1024 * 1024 {
        None
      } else if bytes is [0, 1, 0, 0, ..] {
        Some(Quadratic(truetype_read(bytes)))
      } else {
        Some(Cubic(cff_read(bytes)))
      }
    } catch {
      _ => None
    }
  }
  guard self.embedded.get(id) is Some(Some(font)) else { return -1 }
  let path = try {
    match font {
      Cubic(cff) => cff.outline(code)
      Quadratic(tt) => tt.outline(gid)
    }
  } catch {
    _ => {
      self.path_ids[key] = -1
      return -1
    }
  }
  self.path_budget -= path.length()
  let index = self.paths.length()
  self.path_ids[key] = index
  self.paths.push(path)
  index
}
