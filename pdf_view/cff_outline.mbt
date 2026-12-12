///|
/// Type 2 outlines in 1000-unit glyph space. Instructions are decoded only
/// into move, line and cubic data for the browser's non-executable Path2D.
priv struct GlyphPen {
  font : CffFont
  subroutines : Array[Int32]
  path : StringBuilder
  args : Array[Double]
  mut x : Double
  mut y : Double
  mut stems : Int32
  mut remaining : Int32
}

///|
fn GlyphPen::step(
  self : GlyphPen,
  dx : Double,
  dy : Double,
  start : Bool,
) -> Unit {
  if start {
    if !self.path.is_empty() {
      self.path.write_string("Z")
    }
    self.path.write_string("M")
  } else {
    self.path.write_string("L")
  }
  self.x += dx
  self.y += dy
  self.path.write_string("\{self.x} \{self.y}")
}

///|
fn GlyphPen::curve(
  self : GlyphPen,
  a : Double,
  b : Double,
  c : Double,
  d : Double,
  e : Double,
  f : Double,
) -> Unit {
  let x1 = self.x + a
  let y1 = self.y + b
  let x2 = x1 + c
  let y2 = y1 + d
  self.x = x2 + e
  self.y = y2 + f
  self.path.write_string("C\{x1} \{y1} \{x2} \{y2} \{self.x} \{self.y}")
}

///|
fn GlyphPen::trace(
  self : GlyphPen,
  index : Array[Int32],
  id : Int32,
  depth : Int32,
) -> Unit raise {
  guard depth <= 10 && id >= 0 && id < index.length() - 1 else {
    fail("CFF subroutine bounds")
  }
  let c : FontCursor = {
    data: self.font.data,
    pos: index[id],
    end: index[id + 1],
  }
  let a = self.args
  while c.pos < c.end {
    self.remaining -= 1
    guard self.remaining >= 0 && a.length() <= 48 else {
      fail("CFF instruction limit")
    }
    let op = c.byte()
    if op == 28 || op >= 32 {
      a.push(
        if op == 255 {
          c.read(4).to_double() / 65536.0
        } else {
          c.number(op).to_double()
        },
      )
      continue
    }
    let n = a.length()
    match op {
      1 | 3 | 18 | 23 => self.stems += n / 2
      19 | 20 => {
        self.stems += n / 2
        c.pos += (self.stems + 7) / 8
        guard c.pos <= c.end else { fail("Truncated CFF hint mask") }
      }
      10 | 29 => {
        let subrs = if op == 10 { self.subroutines } else { self.font.global }
        let bias = if subrs.length() <= 1240 {
          107
        } else if subrs.length() <= 33900 {
          1131
        } else {
          32768
        }
        guard a.pop() is Some(target) else { fail("CFF subroutine index") }
        self.trace(subrs, target.to_int() + bias, depth + 1)
        continue
      }
      11 => return
      14 => {
        guard n <= 1 else { fail("CFF composite glyph") }
        return
      }
      4 if n >= 1 => self.step(0.0, a[n - 1], true)
      21 if n >= 2 => self.step(a[n - 2], a[n - 1], true)
      22 if n >= 1 => self.step(a[n - 1], 0.0, true)
      5 | 25 => {
        let limit = if op == 25 { n - 6 } else { n }
        guard limit >= 0 && limit % 2 == 0 else { fail("CFF line") }
        for i = 0; i < limit; i = i + 2 {
          self.step(a[i], a[i + 1], false)
        }
        if op == 25 {
          self.curve(
            a[limit],
            a[limit + 1],
            a[limit + 2],
            a[limit + 3],
            a[limit + 4],
            a[limit + 5],
          )
        }
      }
      6 | 7 =>
        for i, v in a {
          if i % 2 == op - 6 {
            self.step(v, 0.0, false)
          } else {
            self.step(0.0, v, false)
          }
        }
      8 | 24 => {
        let limit = if op == 24 { n - 2 } else { n }
        guard limit >= 0 && limit % 6 == 0 else { fail("CFF curve") }
        for i = 0; i < limit; i = i + 6 {
          self.curve(a[i], a[i + 1], a[i + 2], a[i + 3], a[i + 4], a[i + 5])
        }
        if op == 24 {
          self.step(a[limit], a[limit + 1], false)
        }
      }
      26 | 27 => {
        guard n % 4 <= 1 else { fail("CFF parallel curve") }
        let mut extra = if n % 4 == 1 { a[0] } else { 0.0 }
        for i = n % 4; i < n; i = i + 4 {
          if op == 26 {
            self.curve(extra, a[i], a[i + 1], a[i + 2], 0.0, a[i + 3])
          } else {
            self.curve(a[i], extra, a[i + 1], a[i + 2], a[i + 3], 0.0)
          }
          extra = 0.0
        }
      }
      30 | 31 => {
        guard n % 4 <= 1 else { fail("CFF alternating curve") }
        let mut horizontal = op == 31
        for i = 0; i + 3 < n; i = i + 4 {
          let extra = if i + 5 == n { a[i + 4] } else { 0.0 }
          if horizontal {
            self.curve(a[i], 0.0, a[i + 1], a[i + 2], extra, a[i + 3])
          } else {
            self.curve(0.0, a[i], a[i + 1], a[i + 2], a[i + 3], extra)
          }
          horizontal = !horizontal
        }
      }
      12 =>
        match c.byte() {
          34 if n == 7 => {
            self.curve(a[0], 0.0, a[1], a[2], a[3], 0.0)
            self.curve(a[4], 0.0, a[5], -a[2], a[6], 0.0)
          }
          35 if n == 13 => {
            self.curve(a[0], a[1], a[2], a[3], a[4], a[5])
            self.curve(a[6], a[7], a[8], a[9], a[10], a[11])
          }
          36 if n == 9 => {
            self.curve(a[0], a[1], a[2], a[3], a[4], 0.0)
            self.curve(a[5], 0.0, a[6], a[7], a[8], -a[1] - a[3] - a[7])
          }
          37 if n == 11 => {
            let x = a[0] + a[2] + a[4] + a[6] + a[8]
            let y = a[1] + a[3] + a[5] + a[7] + a[9]
            self.curve(a[0], a[1], a[2], a[3], a[4], a[5])
            if x.abs() > y.abs() {
              self.curve(a[6], a[7], a[8], a[9], a[10], -y)
            } else {
              self.curve(a[6], a[7], a[8], a[9], -x, a[10])
            }
          }
          _ => fail("Unsupported CFF operator")
        }
      _ => fail("Invalid CFF operator")
    }
    a.clear()
  }
}

///|
fn CffFont::outline(self : CffFont, code : Int32) -> String raise {
  guard self.codes.get(code) is Some(id) &&
    self.fd.get(id) is Some(fd) &&
    self.locals.get(fd) is Some(subroutines) else {
    fail("Missing CFF glyph")
  }
  let pen : GlyphPen = {
    font: self,
    subroutines,
    path: StringBuilder(),
    args: [],
    x: 0.0,
    y: 0.0,
    stems: 0,
    remaining: 8192,
  }
  pen.trace(self.starts, id, 0)
  if !pen.path.is_empty() {
    pen.path.write_string("Z")
  }
  pen.path.to_string()
}
