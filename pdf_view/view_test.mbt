///|
fn source(content : String, resources~ : String = "") -> Bytes {
  let objects = [
    "<< /Type /Catalog /Pages 2 0 R >>",
    "<< /Type /Pages /Kids [3 0 R] /Count 1 >>",
    "<< /Type /Page /Parent 2 0 R /MediaBox [0 0 612 792] /CropBox [10 20 410 520] /Rotate 90 /Resources << /Font << /F1 4 0 R >> /XObject << /P 6 0 R >> \{resources} >> /Contents 5 0 R >>",
    "<< /Type /Font /Subtype /Type1 /BaseFont /Helvetica >>",
    "<< /Length \{content.length()} >>\nstream\n\{content}\nendstream",
    "<< /Type /XObject /Subtype /Image /Width 1 /Height 1 /ColorSpace /DeviceRGB /BitsPerComponent 8 /Length 3 >>\nstream\nRGB\nendstream",
  ]
  let output = StringBuilder()
  output.write_string("%PDF-1.4\n")
  let offsets : Array[Int32] = []
  for index, object in objects {
    offsets.push(output.to_string().length())
    output.write_string("\{index + 1} 0 obj\n\{object}\nendobj\n")
  }
  let xref = output.to_string().length()
  output.write_string("xref\n0 7\n0000000000 65535 f \n")
  for offset in offsets {
    let digits = offset.to_string()
    output.write_string(
      "0".repeat(10 - digits.length()) + digits + " 00000 n \n",
    )
  }
  output.write_string(
    "trailer\n<< /Size 7 /Root 1 0 R >>\nstartxref\n\{xref}\n%%EOF",
  )
  @utf8.encode(output.to_string())
}

///|
test "view renders bounded pages with images, graphics state, fonts and rotation" {
  let doc = @pdf_view.open(
    source("q 20 0 0 20 18 18 cm /P Do Q BT /F1 12 Tf 10 40 Td (A) Tj ET"),
  )
  assert_eq(doc.page_count(), 1)
  let display = doc.display_page(1)
  assert_true(
    display
    is { "width": 400, "height": 500, "rotate": 90, "x": 10, "y": 20, .. },
  )
  assert_true(
    display is { "images": [{ "type": "rgb", "bytes": "UkdC", .. }], .. },
  )
  assert_true(
    display
    is {
      "ops": [
        ["q"],
        ["cm", ..],
        ["image", 0],
        ["Q"],
        ["font", "/Helvetica"],
        ["text", ..],
      ],
      ..
    },
  )
  assert_true((Some(doc.display_page(0)) catch { _ => None }) is None)
  assert_true((Some(doc.display_page(2)) catch { _ => None }) is None)
}

///|
test "unsupported paints are explicit errors" {
  let doc = @pdf_view.open(source("/Shading1 sh"))
  assert_true((Some(doc.display_page(1)) catch { _ => None }) is None)
}

///|
test "stitching joins colour ramps and calculator functions are rejected" {
  let segment = "<< /FunctionType 2 /Domain [0 1] /N 1 >>"
  let ramp = "<< /FunctionType 3 /Domain [0 1] /Functions [\{segment} \{segment}] /Bounds [0.5] /Encode [0 1 1 0] >>"
  let params = "/ShadingType 2 /Coords [0 0 100 0] /ColorSpace /DeviceGray"
  let doc = @pdf_view.open(
    source(
      "/A sh",
      resources="/Shading << /A << \{params} /Function \{ramp} >> >>",
    ),
  )
  guard doc.display_page(1)
    is { "ops": [["shading", _, Array(stops), _, _]], .. } else {
    fail("missing gradient")
  }
  assert_true(stops[0] is [0])
  assert_true(stops[32] is [1])
  assert_true(stops[64] is [0])
  let unsupported = @pdf_view.open(
    source(
      "/B sh",
      resources="/Shading << /B << \{params} /Function << /FunctionType 4 >> >> >>",
    ),
  )
  assert_true((Some(unsupported.display_page(1)) catch { _ => None }) is None)
}

///|
test "decoded inline images and packed one-bit stencils retain row sizes" {
  let doc = @pdf_view.open(
    source(
      "BI /W 2 /H 1 /BPC 8 /CS /RGB /F /AHx ID ff00000000ff> EI BI /W 8 /H 1 /IM true /D [1 0] /F /AHx ID aa> EI",
    ),
  )
  let display = doc.display_page(1)
  assert_true(
    display
    is {
      "images": [
        { "type": "rgb", "bytes": "/wAAAAD/", "width": 2, .. },
        { "type": "stencil", "bytes": "qg==", "invert": true, .. },
      ],
      ..
    },
  )
}

///|
test "interpolated axial and radial shadings map to canvas stops" {
  let ramp = "/ColorSpace /DeviceRGB /Function << /FunctionType 2 /Domain [0 1] /C0 [1 0 0] /C1 [0 0 1] /N 1 >>"
  let resources = "/Shading << /A << /ShadingType 2 /Coords [0 0 100 0] /Extend [true false] \{ramp} >> /R << /ShadingType 3 /Coords [50 50 0 50 50 100] \{ramp} >> >>"
  let doc = @pdf_view.open(source("/A sh /R sh", resources~))
  let display = doc.display_page(1)
  assert_true(
    display
    is {
      "ops": [
        ["shading", [0, 0, 100, 0], [[1, 0, 0], ..], [true, false], []],
        ["shading", [50, 50, 0, 50, 50, 100], _, [false, false], []],
      ],
      ..
    },
  )
}
