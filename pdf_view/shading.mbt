///|
/// Only declarative PDF interpolation and stitching are accepted. Sample
/// colour stops inside the worker. No calculator program is passed to hosts.
priv enum Ramp {
  Blend(Array[Double], Array[Double], Double)
  Segments(Array[Double], Array[Double], Array[Ramp])
}

///|
priv struct RampDef {
  low : Double
  high : Double
  ramp : Ramp
}

///|
fn Paint::numbers(
  self : Paint,
  obj : @syntax.PdfObject,
  key : Bytes,
  default_ : Array[Double],
) -> Array[Double] raise {
  match self.doc.lookup_direct(@pdfcore.pdf_name_of_bytes(key), obj) {
    None => default_
    Some(PdfArray(values)) if values.length() <= 128 => {
      let data = []
      for item in values {
        data.push(self.doc.get_number(item))
      }
      data
    }
    _ => fail("Invalid PDF shading parameters")
  }
}

///|
fn Paint::ramp(
  self : Paint,
  obj : @syntax.PdfObject,
  depth : Int32,
) -> RampDef raise {
  guard depth <= 4 else { fail("Nested PDF shading limit") }
  self.take(32)
  let doc = self.doc
  guard self.numbers(obj, b"/Domain", [0.0, 1.0]) is [low, high] && low < high else {
    fail("Invalid shading domain")
  }
  let ramp : Ramp = match
    doc.lookup_direct(@pdfcore.pdf_name_of_bytes(b"/FunctionType"), obj) {
    Some(PdfInteger(2)) => {
      let start = self.numbers(obj, b"/C0", [0.0])
      let end = self.numbers(obj, b"/C1", [1.0])
      guard start.length() == end.length() &&
        start.length() <= 4 &&
        doc.lookup_direct(@pdfcore.pdf_name_of_bytes(b"/N"), obj) is Some(power) else {
        fail("Invalid shading interpolation")
      }
      Blend(start, end, doc.get_number(power))
    }
    Some(PdfInteger(3)) => {
      let bounds = self.numbers(obj, b"/Bounds", [])
      let encode = self.numbers(obj, b"/Encode", [])
      guard doc.lookup_direct(@pdfcore.pdf_name_of_bytes(b"/Functions"), obj)
        is Some(PdfArray(functions)) &&
        bounds.length() + 1 == functions.length() &&
        encode.length() == functions.length() * 2 else {
        fail("Invalid shading stitch")
      }
      let edges = [low]
      let ranges = []
      for i, part in functions {
        let edge = bounds.get(i).unwrap_or(high)
        guard edge > edges[i] else { fail("Invalid shading stop") }
        edges.push(edge)
        ranges.push(self.ramp(doc.direct(part), depth + 1).ramp)
      }
      Segments(edges, encode, ranges)
    }
    _ => fail("Unsupported PDF shading function")
  }
  { low, high, ramp, }
}

///|
fn Ramp::sample(self : Ramp, value : Double, out : Array[Double]) -> Unit raise {
  match self {
    Blend(start, end, power) => {
      let weight = @math.pow(value, power)
      guard weight.is_finite() else { fail("Invalid shading exponent") }
      for i, base in start {
        out.push(base + (end[i] - base) * weight)
      }
    }
    Segments(edges, encode, parts) => {
      let mut i = 0
      while i + 1 < parts.length() && value >= edges[i + 1] {
        i += 1
      }
      let t = (value - edges[i]) / (edges[i + 1] - edges[i])
      parts[i].sample(
        encode[2 * i] + (encode[2 * i + 1] - encode[2 * i]) * t,
        out,
      )
    }
  }
}

///|
fn Paint::shading(
  self : Paint,
  resources : @syntax.PdfObject,
  name : @pdfcore.PdfName,
) -> Unit raise {
  let doc = self.doc
  guard doc.lookup_chain(resources, [
      @pdfcore.pdf_name_of_bytes(b"/Shading"),
      name,
    ])
    is Some(obj) &&
    doc.lookup_direct(@pdfcore.pdf_name_of_bytes(b"/ColorSpace"), obj)
    is Some(PdfNameObject(space)) &&
    doc.lookup_direct(@pdfcore.pdf_name_of_bytes(b"/Function"), obj)
    is Some(fn_obj) &&
    self.numbers(obj, b"/Domain", [0.0, 1.0]) is [low, high] else {
    fail("Invalid PDF shading")
  }
  let components = match space.bytes() {
    b"/DeviceRGB" => 3
    b"/DeviceGray" => 1
    b"/DeviceCMYK" => 4
    _ => fail("Unsupported PDF shading space")
  }
  let coords = self.numbers(obj, b"/Coords", [])
  match
    (
      doc.lookup_direct(@pdfcore.pdf_name_of_bytes(b"/ShadingType"), obj),
      coords.length(),
    ) {
    (Some(PdfInteger(2)), 4) | (Some(PdfInteger(3)), 6) => ()
    _ => fail("Unsupported PDF shading type")
  }
  let ends : Array[Bool] = match
    doc.lookup_direct(@pdfcore.pdf_name_of_bytes(b"/Extend"), obj) {
    Some(PdfArray([PdfBoolean(a), PdfBoolean(b)])) => [a, b]
    _ => [false, false]
  }
  let ramps = []
  if fn_obj is PdfArray(parts) {
    guard parts.length() == components else {
      fail("Invalid shading component count")
    }
    for f in parts {
      ramps.push(self.ramp(doc.direct(f), 0))
    }
  } else {
    ramps.push(self.ramp(fn_obj, 0))
  }
  self.take(65)
  let stops : Array[Array[Double]] = []
  for i in 0..<=64 {
    let t = low + (high - low) * i.to_double() / 64.0
    let color = []
    for part in ramps {
      part.ramp.sample(t.max(part.low).min(part.high), color)
    }
    guard color.length() == components else {
      fail("Invalid PDF shading colour")
    }
    stops.push(color)
  }
  let box = self.numbers(obj, b"/BBox", [])
  guard box.length() == 0 || box.length() == 4 else {
    fail("Invalid shading bounds")
  }
  self.ops.push(["shading", coords, stops, ends, box])
}
