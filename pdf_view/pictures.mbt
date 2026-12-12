///|
fn Paint::external(
  self : Paint,
  resources : @syntax.PdfObject,
  name : @pdfcore.PdfName,
  state : @pdf.PdfContentOperatorState,
  depth : Int32,
) -> Unit raise {
  let doc = self.doc
  guard doc.lookup_chain(resources, [
      @pdfcore.pdf_name_of_bytes(b"/XObject"),
      name,
    ])
    is Some(obj) else {
    fail("Missing PDF object")
  }
  if doc.content_form_xobject_ops(resources, name) is Some(ops) {
    let matrix = doc.parse_matrix(@pdfcore.pdf_name_of_bytes(b"/Matrix"), obj)
    self.ops.push(["q"])
    self.ops.push(matrix_op(matrix))
    if doc.lookup_direct(@pdfcore.pdf_name_of_bytes(b"/BBox"), obj)
      is Some(bounds) {
      let box = doc.parse_rectangle(bounds)
      self.ops.push([
        "re",
        box.min_x,
        box.min_y,
        box.max_x - box.min_x,
        box.max_y - box.min_y,
      ])
      self.ops.push(["W"])
      self.ops.push(["n"])
    }
    let nested = doc
      .content_form_xobject_resources(resources, name)
      .unwrap_or(resources)
    self.paint(
      ops,
      nested,
      { ..state, text_state: { ..state.text_state, font_cache: [], }, },
      depth + 1,
    )
    self.ops.push(["Q"])
    return
  }
  self.image(resources, obj)
}

///|
fn Paint::image(
  self : Paint,
  resources : @syntax.PdfObject,
  obj : @syntax.PdfObject,
) -> Unit raise {
  let doc = self.doc
  guard doc.lookup_direct_or_else(
      @pdfcore.pdf_name_of_bytes(b"/Width"),
      @pdfcore.pdf_name_of_bytes(b"/W"),
      obj,
    )
    is Some(PdfInteger(w)) &&
    doc.lookup_direct_or_else(
      @pdfcore.pdf_name_of_bytes(b"/Height"),
      @pdfcore.pdf_name_of_bytes(b"/H"),
      obj,
    )
    is Some(PdfInteger(h)) &&
    w > 0 &&
    h > 0 &&
    w <= 16384 &&
    h <= 16384 &&
    w <= self.image_budget / 3 / h else {
    fail("PDF image limit")
  }
  self.image_budget -= w * h * 3
  self.ops.push(["image", self.images.length()])
  let interpolate = doc.lookup_direct_or_else(
      @pdfcore.pdf_name_of_bytes(b"/Interpolate"),
      @pdfcore.pdf_name_of_bytes(b"/I"),
      obj,
    )
    is Some(PdfBoolean(true))
  if doc.lookup_direct_or_else(
      @pdfcore.pdf_name_of_bytes(b"/ImageMask"),
      @pdfcore.pdf_name_of_bytes(b"/IM"),
      obj,
    )
    is Some(PdfBoolean(true)) {
    let data = doc.pdf_decode_stream(obj).stream_bytes()
    guard data.length() == (w + 7) / 8 * h else {
      fail("Invalid PDF stencil data")
    }
    let invert = match
      doc.lookup_direct_or_else(
        @pdfcore.pdf_name_of_bytes(b"/Decode"),
        @pdfcore.pdf_name_of_bytes(b"/D"),
        obj,
      ) {
      Some(PdfArray([first, second])) =>
        doc.get_number(first) > doc.get_number(second)
      _ => false
    }
    self.images.push({
      "type": "stencil",
      "interpolate": interpolate,
      "bytes": @base64.encode(data),
      "width": w,
      "height": h,
      "invert": invert,
    })
    return
  }
  let alpha : Json = if doc.lookup_direct(
      @pdfcore.pdf_name_of_bytes(b"/SMask"),
      obj,
    )
    is Some(mask) {
    guard doc.lookup_direct(@pdfcore.pdf_name_of_bytes(b"/Width"), mask)
      is Some(PdfInteger(mw)) &&
      doc.lookup_direct(@pdfcore.pdf_name_of_bytes(b"/Height"), mask)
      is Some(PdfInteger(mh)) &&
      mw == w &&
      mh == h &&
      doc.get_image_24bpp(resources, mask) is PdfRawImage(_, _, PdfBPP24, data) else {
      fail("Unsupported PDF alpha mask")
    }
    Json::string(@base64.encode(data))
  } else {
    Json::null()
  }
  match doc.get_image_24bpp(resources, obj) {
    PdfJPEG(data, _) =>
      self.images.push({
        "type": "jpeg",
        "interpolate": interpolate,
        "bytes": @base64.encode(data),
        "width": w,
        "height": h,
        "alpha": alpha,
      })
    PdfRawImage(_, _, PdfBPP24, data) =>
      self.images.push({
        "type": "rgb",
        "interpolate": interpolate,
        "bytes": @base64.encode(data),
        "width": w,
        "height": h,
        "alpha": alpha,
      })
    _ => fail("Unsupported PDF image codec")
  }
}
