///|
/// CIDFontType2 with Identity-H/V selects glyphs by CID or the explicit
/// CIDToGIDMap. The text extractor's Unicode string is for fallback only.
fn Paint::cid_table(self : Paint, font : @syntax.PdfObject) -> Bytes? {
  let doc = self.doc
  guard doc.lookup_direct(@pdfcore.pdf_name_of_bytes(b"/DescendantFonts"), font)
    is Some(PdfArray([child, ..])) else {
    return None
  }
  match
    doc.lookup_direct(
      @pdfcore.pdf_name_of_bytes(b"/CIDToGIDMap"),
      doc.direct(child),
    ) {
    None => None
    Some(PdfNameObject(name)) if name.bytes() == b"/Identity" => None
    Some(stream) => {
      let data = doc.pdf_decode_stream(stream).stream_bytes() catch {
          _ => return Some(b"")
        }
      Some(if data.length() <= 131072 { data } else { b"" })
    }
  }
}

///|
fn cid_gid(table : Bytes?, code : Int32) -> Int32 {
  if code < 0 || code > 65535 {
    return -1
  }
  match table {
    None => code
    Some(data) if code < data.length() / 2 =>
      data[2 * code].to_int() * 256 + data[2 * code + 1].to_int()
    _ => -1
  }
}

///|
priv struct TrueType {
  bytes : Bytes
  units : Int32
  offsets : Array[Int32]
}

///|
fn truetype_read(bytes : Bytes) -> TrueType raise {
  let c : FontCursor = { data: bytes, pos: 4, end: bytes.length(), }
  let count = c.read(2)
  guard count <= 256 else { fail("Font table count") }
  let tables : Map[Int32, (Int32, Int32)] = Map([])
  c.pos = 12
  for _ in 0..<count {
    let tag = c.read(4)
    c.pos += 4
    let offset = c.read(4)
    let length = c.read(4)
    guard offset >= 0 && length >= 0 && offset <= bytes.length() - length else {
      fail("Font table bounds")
    }
    tables[tag] = (offset, length)
  }
  guard tables.get(0x68656164) is Some((head, h)) &&
    h >= 54 &&
    tables.get(0x6d617870) is Some((maxp, m)) &&
    m >= 6 &&
    tables.get(0x6c6f6361) is Some((loca, l)) &&
    tables.get(0x676c7966) is Some((glyf, g)) else {
    fail("Missing font tables")
  }
  c.pos = head + 18
  let units = c.read(2)
  c.pos = head + 50
  let format = c.read(2)
  c.pos = maxp + 4
  let glyphs = c.read(2)
  let size = if format == 0 { 2 } else { 4 }
  guard format <= 1 && units >= 16 && units <= 16384 && (glyphs + 1) * size <= l else {
    fail("Invalid font metrics")
  }
  c.pos = loca
  let offsets = []
  let mut minimum = 0
  for _ in 0..<=glyphs {
    let offset = if format == 0 { 2 * c.read(2) } else { c.read(4) }
    guard offset >= minimum && offset <= g else { fail("Invalid glyph offset") }
    minimum = offset
    offsets.push(glyf + offset)
  }
  { bytes, units, offsets, }
}

///|
fn FontCursor::signed(self : FontCursor, n : Int32) -> Int32 raise {
  let shift = 32 - 8 * n
  self.read(n) << shift >> shift
}

///|
fn FontCursor::coordinates(
  self : FontCursor,
  flags : Array[Int32],
  short : Int32,
  same : Int32,
) -> Array[Double] raise {
  let values = []
  let mut position = 0
  for flag in flags {
    if (flag & short) != 0 {
      let delta = self.byte()
      position += if (flag & same) != 0 { delta } else { -delta }
    } else if (flag & same) == 0 {
      position += self.signed(2)
    }
    values.push(position.to_double())
  }
  values
}

///|
priv struct TTPen {
  font : TrueType
  output : StringBuilder
  mut remaining : Int32
}

///|
priv struct TTPoint {
  x : Double
  y : Double
  on : Bool
}

///|
fn TTPoint::mid(self : TTPoint, next : TTPoint) -> TTPoint {
  { x: (self.x + next.x) / 2.0, y: (self.y + next.y) / 2.0, on: true, }
}

///|
fn TTPen::contour(
  self : TTPen,
  points : Array[TTPoint],
  first : Int32,
  last : Int32,
) -> Unit {
  let start = if points[first].on {
    points[first]
  } else if points[last].on {
    points[last]
  } else {
    points[first].mid(points[last])
  }
  self.output.write_string("M\{start.x} \{start.y}")
  let mut control : TTPoint? = None
  let begin = if points[first].on { first + 1 } else { first }
  for i in begin..<=last {
    let p = points[i]
    if control is Some(q) {
      let end = if p.on { p } else { q.mid(p) }
      self.output.write_string("Q\{q.x} \{q.y} \{end.x} \{end.y}")
    } else if p.on {
      self.output.write_string("L\{p.x} \{p.y}")
    }
    control = if p.on { None } else { Some(p) }
  }
  if control is Some(q) {
    self.output.write_string("Q\{q.x} \{q.y} \{start.x} \{start.y}")
  }
  self.output.write_string("Z")
}

///|
fn TTPen::trace(
  self : TTPen,
  gid : Int32,
  transform : (Double, Double, Double, Double, Double, Double),
  depth : Int32,
) -> Unit raise {
  let offsets = self.font.offsets
  self.remaining -= 16
  guard self.remaining >= 0 &&
    depth < 10 &&
    gid > 0 &&
    gid < offsets.length() - 1 else {
    fail("Glyph complexity or index")
  }
  let cursor : FontCursor = {
    data: self.font.bytes,
    pos: offsets[gid],
    end: offsets[gid + 1],
  }
  if cursor.pos == cursor.end {
    return
  }
  let contours = cursor.signed(2)
  cursor.pos += 8
  let (a, b, c, d, e, f) = transform
  if contours < 0 {
    // Composite glyph. TrueType instructions are deliberately never run.
    for ;; {
      let flags = cursor.read(2)
      let child = cursor.read(2)
      guard (flags & 2) != 0 && (flags & 2048) == 0 else {
        fail("Unsupported glyph alignment")
      }
      let size = if (flags & 1) != 0 { 2 } else { 1 }
      let dx = cursor.signed(size).to_double()
      let dy = cursor.signed(size).to_double()
      let (xx, xy, yx, yy) = if (flags & 8) != 0 {
        let s = cursor.signed(2).to_double() / 16384.0
        (s, 0.0, 0.0, s)
      } else if (flags & 64) != 0 {
        (
          cursor.signed(2).to_double() / 16384.0,
          0.0,
          0.0,
          cursor.signed(2).to_double() / 16384.0,
        )
      } else if (flags & 128) != 0 {
        (
          cursor.signed(2).to_double() / 16384.0,
          cursor.signed(2).to_double() / 16384.0,
          cursor.signed(2).to_double() / 16384.0,
          cursor.signed(2).to_double() / 16384.0,
        )
      } else {
        (1.0, 0.0, 0.0, 1.0)
      }
      self.trace(
        child,
        (
          a * xx + c * xy,
          b * xx + d * xy,
          a * yx + c * yy,
          b * yx + d * yy,
          a * dx + c * dy + e,
          b * dx + d * dy + f,
        ),
        depth + 1,
      )
      if (flags & 32) == 0 {
        break
      }
    }
    return
  }
  if contours == 0 {
    return
  }
  guard contours <= 2048 else { fail("Too many glyph contours") }
  let ends = []
  let mut count = 0
  for _ in 0..<contours {
    let end = cursor.read(2)
    guard end >= count else { fail("Overlapping glyph contours") }
    ends.push(end)
    count = end + 1
  }
  self.remaining -= count
  guard self.remaining >= 0 else { fail("Glyph point limit") }
  let instructions = cursor.read(2)
  cursor.pos += instructions
  let flags = []
  while flags.length() < count {
    let flag = cursor.byte()
    let repeats = if (flag & 8) != 0 { cursor.byte() } else { 0 }
    guard flags.length() + repeats < count else { fail("Invalid glyph repeat") }
    for _ in 0..<=repeats {
      flags.push(flag)
    }
  }
  let xs = cursor.coordinates(flags, 2, 16)
  let ys = cursor.coordinates(flags, 4, 32)
  let points : Array[TTPoint] = []
  for i, flag in flags {
    points.push({
      x: a * xs[i] + c * ys[i] + e,
      y: b * xs[i] + d * ys[i] + f,
      on: (flag & 1) != 0,
    })
  }
  let mut first = 0
  for last in ends {
    self.contour(points, first, last)
    first = last + 1
  }
}

///|
fn TrueType::outline(self : TrueType, gid : Int32) -> String raise {
  let pen : TTPen = { font: self, output: StringBuilder(), remaining: 16384, }
  let s = 1000.0 / self.units.to_double()
  pen.trace(gid, (s, 0.0, 0.0, s, 0.0, 0.0), 0)
  guard !pen.output.is_empty() else { fail("Empty glyph") }
  pen.output.to_string()
}
