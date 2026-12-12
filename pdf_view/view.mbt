///|
/// An isolated document session. Content streams are visited on demand,
/// preserving the source bytes for download and the original page order.
pub struct Document {
  priv source : @pdf.PdfDocument
  priv pages : Array[@page.PdfPage]
}

///|
/// Open a non-encrypted PDF for visual preview. Reject malformed input
/// rather than pretending that blank page content was rendered.
///
/// ```mbt check
/// test {
///   assert_true((Some(@pdf_view.open(b"not a PDF")) catch { _ => None }) is None)
/// }
/// ```
pub fn open(bytes : Bytes) -> Document raise {
  guard bytes.length() <= 32 * 1024 * 1024 &&
    bytes.length() >= 5 &&
    bytes[:5] == b"%PDF-"[:] else {
    fail("Invalid PDF input")
  }
  let source = @pdf.pdf_read_document_from_bytes(bytes)
  guard !source.is_encrypted() else { fail("Encrypted PDF") }
  let count = source.pages_of_pagetree_quick()
  guard count > 0 && count <= 4096 else { fail("PDF page count limit") }
  let pages = source.pages_of_pagetree()
  guard pages.length() == count else { fail("PDF tree mismatch") }
  { source, pages, }
}

///|
/// Return the number of pages without rendering any of them.
pub fn Document::page_count(self : Document) -> Int32 {
  self.pages.length()
}

///|
priv struct Paint {
  doc : @pdf.PdfDocument
  ops : Array[Json]
  images : Array[Json]
  embedded : Map[Int32, EmbeddedFont?]
  paths : Array[String]
  path_ids : Map[String, Int32]
  mut path_budget : Int32
  mut remaining : Int32
  mut image_budget : Int32
  mut fonts : Bool
}

///|
fn Paint::take(self : Paint, count : Int32) -> Unit raise {
  guard count >= 0 && count <= self.remaining else {
    fail("PDF operation limit")
  }
  self.remaining -= count
}

///|
/// Build a bounded display list for a one-based page. The host controls
/// pixel scale, clipping and font substitution. No action is followed.
pub fn Document::display_page(self : Document, number : Int32) -> Json raise {
  guard number > 0 && number <= self.pages.length() else {
    fail("Invalid PDF page")
  }
  let page = self.pages[number - 1]
  let source = self.source
  let box = source.parse_rectangle(
    source
    .lookup_direct(@pdfcore.pdf_name_of_bytes(b"/CropBox"), page.rest)
    .unwrap_or(page.mediabox),
  )
  let w = box.max_x - box.min_x
  let h = box.max_y - box.min_y
  guard w > 0 && h > 0 && w <= 100000 && h <= 100000 else {
    fail("Invalid PDF size")
  }
  let init = @pdf.pdf_content_initial_operator_state(
    box.min_x,
    box.min_y,
    box.max_x,
    box.max_y,
  )
  let state : Paint = {
    doc: source,
    ops: [],
    images: [],
    embedded: Map([]),
    paths: [],
    path_ids: Map([]),
    path_budget: 8 * 1024 * 1024,
    remaining: 200000,
    image_budget: 24 * 1024 * 1024,
    fonts: false,
  }
  let ops = source.parse_content_ops_with_resources(
    page.resources,
    page.content,
  )
  state.paint(ops, page.resources, init, 0)
  {
    "schema": "moonleaf.pdf.page.v1",
    "number": number,
    "x": box.min_x,
    "y": box.min_y,
    "width": w,
    "height": h,
    "rotate": @page.pdf_page_int_of_rotation(page.rotate),
    "ops": state.ops,
    "images": state.images,
    "paths": state.paths,
    "systemFonts": state.fonts,
  }
}

///|
fn matrix_op(m : @geometry.TransformMatrix) -> Json {
  ["cm", m.a, m.b, m.c, m.d, m.e, m.f]
}

///|
fn Paint::text(
  self : Paint,
  state : @pdf.PdfContentOperatorState,
  op : @content.PdfContentOp,
  glyph_map : Bytes?,
) -> @pdf.PdfContentOperatorState raise {
  let text = state.text_state
  let font = text.current_font
  let result = text.content_apply_text_op(
    font, @geometry.transform_identity_matrix, op,
  )
  self.take(result.glyphs.length())
  if text.rendering_mode != 3 {
    let extractor = font.text_extractor()
    let file = font.embedded_fontfile_number()
    let identity = font.is_identity_h() || font.is_identity_v()
    let values : Array[Json] = []
    for glyph in result.glyphs {
      let path = if file is Some(id) {
        let gid = if identity { cid_gid(glyph_map, glyph.charcode) } else { -1 }
        self.outline_id(id, glyph.charcode, gid)
      } else {
        -1
      }
      let encoded = font.content_bytes_of_charcode(glyph.charcode)
      let decoded = @utf8.decode(
        @pdf.pdf_utf8_of_codepoints(extractor.codepoints_of_text(encoded)),
      ) catch {
        error => if path >= 0 { "" } else { raise error }
      }
      let m = glyph.text_matrix
      if path < 0 && !decoded.trim().is_empty() {
        if text.rendering_mode >= 4 {
          fail("Missing PDF text clipping outline")
        }
        self.fonts = true
      }
      values.push([
        m.a,
        m.b,
        m.c,
        m.d,
        m.e,
        m.f,
        decoded,
        glyph.width,
        glyph.pvx,
        glyph.pvy,
        path,
      ])
    }
    self.ops.push([
      "text",
      text.font_size,
      text.horizontal_scaling,
      text.rise,
      text.rendering_mode,
      values,
    ])
  }
  { ..state, text_state: result.text_state, }
}

///|
fn Paint::paint(
  self : Paint,
  ops : Array[@content.PdfContentOp],
  resources : @syntax.PdfObject,
  initial : @pdf.PdfContentOperatorState,
  depth : Int32,
) -> Unit raise {
  guard depth <= 16 else { fail("PDF form nesting") }
  self.take(ops.length())
  let stack : Array[@pdf.PdfContentOperatorState] = []
  let out = self.ops
  let glyph_maps : Map[String, Bytes] = Map([])
  let mut clipping = false
  let mut state = initial
  for op in ops {
    match op {
      Op_q => {
        guard stack.length() < 256 else { fail("PDF save depth") }
        stack.push(state)
        out.push(["q"])
      }
      Op_Q => {
        guard stack.pop() is Some(saved) else { fail("Unbalanced PDF restore") }
        state = saved
        out.push(["Q"])
      }
      Op_cm(m) => out.push(matrix_op(m))
      Op_w(w) => out.push(["w", w])
      Op_J(v) => out.push(["J", v])
      Op_j(v) => out.push(["j", v])
      Op_M(v) => out.push(["M", v])
      Op_d(pattern, offset) => out.push(["d", pattern, offset])
      Op_m(x, y) => out.push(["m", x, y])
      Op_l(x, y) => out.push(["l", x, y])
      Op_c(a, b, c, d, e, f) => out.push(["c", a, b, c, d, e, f])
      Op_v(a, b, c, d) => out.push(["v", a, b, c, d])
      Op_y(a, b, c, d) => out.push(["y", a, b, c, d])
      Op_h => out.push(["h"])
      Op_re(a, b, c, d) => out.push(["re", a, b, c, d])
      Op_S => out.push(["S"])
      Op_s => out.push(["s"])
      Op_f | Op_F => out.push(["f"])
      Op_fstar => out.push(["f*"])
      Op_B => out.push(["B"])
      Op_Bstar => out.push(["B*"])
      Op_b => out.push(["b"])
      Op_bstar => out.push(["b*"])
      Op_W => out.push(["W"])
      Op_Wstar => out.push(["W*"])
      Op_n => out.push(["n"])
      Op_G(v) => out.push(["stroke", [v]])
      Op_g(v) => out.push(["fill", [v]])
      Op_RG(r, g, b) => out.push(["stroke", [r, g, b]])
      Op_rg(r, g, b) => out.push(["fill", [r, g, b]])
      Op_K(c, m, y, k) => out.push(["stroke", [c, m, y, k]])
      Op_k(c, m, y, k) => out.push(["fill", [c, m, y, k]])
      Op_SC(v) | Op_SCN(v) => out.push(["stroke", v])
      Op_sc(v) | Op_scn(v) => out.push(["fill", v])
      Op_Tf(name, size) => {
        let doc = self.doc
        state = doc.content_apply_font_resource_op(state, resources, name, size)
        let font = doc.lookup_chain(resources, [
          @pdfcore.pdf_name_of_bytes(b"/Font"),
          name,
        ])
        guard font is Some(font) else { fail("Missing PDF font") }
        let key = state.text_state.font
        if !glyph_maps.contains(key) && self.cid_table(font) is Some(table) {
          glyph_maps[key] = table
        }
        let base = match
          doc.lookup_direct(@pdfcore.pdf_name_of_bytes(b"/BaseFont"), font) {
          Some(PdfNameObject(label)) => @utf8.decode_lossy(label.bytes())
          _ => ""
        }
        out.push(["font", base])
      }
      Op_Tj(_) | Op_TJ(_) | Op_quote(_) | Op_double_quote(_, _, _) => {
        if state.text_state.rendering_mode >= 4 {
          clipping = true
        }
        state = self.text(state, op, glyph_maps.get(state.text_state.font))
      }
      Op_BT
      | Op_ET
      | Op_Tc(_)
      | Op_Tw(_)
      | Op_Tz(_)
      | Op_TL(_)
      | Op_Tr(_)
      | Op_Ts(_)
      | Op_Td(_, _)
      | Op_TD(_, _)
      | Op_Tm(_)
      | Op_Tstar => {
        if op is Op_ET && clipping {
          out.push(["clipText"])
          clipping = false
        }
        state = {
          ..state,
          text_state: state.text_state.content_apply_text_state_op(op),
        }
      }
      Op_Do(name) => self.external(resources, name, state, depth)
      Op_InlineImage(dictionary, parms, data) => {
        let image = dictionary.add_dict_entry(
          @pdfcore.pdf_name_of_bytes(b"/Length"),
          PdfInteger(data.length()),
        )
        let image = if parms is Some(params) {
          image.add_dict_entry(
            @pdfcore.pdf_name_of_bytes(b"/DecodeParms"),
            params,
          )
        } else {
          image
        }
        self.image(resources, @syntax.pdf_stream(image, StreamGot(data)))
      }
      Op_sh(name) => self.shading(resources, name)
      Op_gs(name) => {
        state = self.doc.content_apply_extgstate_resource_op(
          state, resources, name,
        )
        out.push([
          "alpha",
          state.alpha_constant_stroke,
          state.alpha_constant_non_stroke,
        ])
      }
      Op_i(_)
      | Op_ri(_)
      | Op_CS(_)
      | Op_cs(_)
      | Op_BMC(_)
      | Op_BDC(_, _)
      | Op_EMC
      | Op_MP(_)
      | Op_DP(_, _)
      | Op_BX
      | Op_EX
      | Op_d0(_, _)
      | Op_d1(_, _, _, _, _, _) => ()
      _ => fail("Unsupported PDF drawing operation")
    }
  }
  guard stack.is_empty() else { fail("Unbalanced PDF state") }
}
