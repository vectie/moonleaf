///|
/// A read-only flow projection. Only the original OPC package is editable.
/// Lists, pictures, note references and math never become editable prose.
///
/// ```mbt check
/// test {
///   let pkg : @opc.Package = { parts: [], }
///   let pkg = pkg.replace_text(
///     "word/document.xml", "<document><body><p><r><t>Example</t></r></p></body></document>",
///   )
///   assert_true(
///     @docx.display_document(pkg) is { "schema": "moonleaf.docx.display.v1", .. },
///   )
/// }
/// ```
pub fn display_document(pkg : @opc.Package) -> Json raise DocxError {
  let state : DisplayState = {
    pkg,
    styles: parse_style_table(pkg),
    numbering: load_numbering(pkg),
    warnings: [],
    images: {},
    index: 0,
    remaining: 150000,
  }
  let source = "word/document.xml"
  let root = display_xml(pkg, source)
  guard root.first_child("body") is Some(body) else {
    raise InvalidDocument("Missing Word body")
  }
  let main = state.part(source)
  let blocks = main.children(body)
  let notes : Map[String, Json] = Map([])
  for kind in ["footnote", "endnote"] {
    let path = "word/" + kind + "s.xml"
    if pkg.has_part(path) {
      let section = state.part(path)
      for note in display_xml(pkg, path).children_named(kind) {
        if note.attribute("id") is Some(id) &&
          note.attribute("type").unwrap_or("normal") == "normal" {
          notes[kind + "-" + id] = Json::array(section.children(note))
        }
      }
    }
  }
  {
    "schema": "moonleaf.docx.display.v1",
    "blocks": blocks,
    "notes": Json::object(notes),
    "images": Json::object(state.images),
  }
}

///|
priv struct DisplayState {
  pkg : @opc.Package
  styles : StyleTable
  numbering : Numbering
  warnings : Array[@scene.Warning]
  images : Map[String, Json]
  mut index : Int32
  mut remaining : Int32
}

///|
fn[T : ToJson] display_field(value : T?) -> Json {
  match value {
    Some(field) => field.to_json()
    None => Json::null()
  }
}

///|
priv struct DisplayPart {
  source : String
  links : Map[String, @opc.Relationship]
  state : DisplayState
}

///|
fn display_xml(
  pkg : @opc.Package,
  path : String,
) -> @xml.Element raise DocxError {
  @xml.parse(pkg.text(path)) catch {
    _ => raise InvalidDocument("Invalid XML part: " + path)
  }
}

///|
fn DisplayState::part(
  self : DisplayState,
  source : String,
) -> DisplayPart raise DocxError {
  let links = Map([])
  if self.pkg.has_part(@opc.relationships_part_name(source)) {
    let rels = self.pkg.relationships(source) catch {
      _ => raise InvalidDocument("Invalid Word relationships")
    }
    for rel in rels {
      links[rel.id] = rel
    }
  }
  { source, links, state: self, }
}

///|
fn DisplayState::consume(self : DisplayState) -> Unit raise DocxError {
  self.remaining -= 1
  if self.remaining < 0 {
    raise InvalidDocument("Display node limit")
  }
}

///|
fn DisplayPart::children(
  self : DisplayPart,
  el : @xml.Element,
) -> Array[Json] raise DocxError {
  let result : Array[Json] = []
  for node in el.child_elements() {
    self.state.consume()
    match node.local_name() {
      "p" => result.push(self.paragraph(node))
      "tbl" => {
        let cols : Array[Int32] = []
        if node.first_child("tblGrid") is Some(grid) {
          for col in grid.children_named("gridCol") {
            cols.push(parse_int_or(col.attribute("w"), 0))
          }
        }
        result.push({
          "kind": "table",
          "columns": cols,
          "children": self.children(node),
        })
      }
      "tr" => result.push({ "kind": "row", "children": self.children(node) })
      "tc" => {
        let pr = node.first_child("tcPr")
        let merge = match child(pr, "vMerge") {
          Some(m) => m.attribute("val").unwrap_or("continue")
          _ => ""
        }
        result.push({
          "kind": "cell",
          "span": nonnegative_int_attr(child(pr, "gridSpan"), "val").unwrap_or(
            1,
          ),
          "merge": merge,
          "background": display_field(string_attr(child(pr, "shd"), "fill")),
          "vertical": display_field(string_attr(child(pr, "vAlign"), "val")),
          "children": self.children(node),
        })
      }
      "sdt" | "sdtContent" | "ins" | "customXml" | "moveTo" =>
        result.append(self.children(node))
      "altChunk" =>
        raise InvalidDocument("External document chunks are disabled")
      _ => ()
    }
  }
  result
}

///|
fn DisplayPart::paragraph(
  self : DisplayPart,
  el : @xml.Element,
) -> Json raise DocxError {
  let state = self.state
  let paragraphs = []
  inspect_element(
    el,
    paragraphs,
    [],
    [],
    state.styles,
    state.numbering,
    state.warnings,
  )
  guard paragraphs.get(0) is Some(info) else {
    raise InvalidDocument("Missing paragraph")
  }
  let index = state.index
  state.index += 1
  let p = info.metadata
  let list : Json = match info.list {
    Some(value) =>
      {
        "id": value.num_id,
        "level": value.level,
        "format": value.format,
        "label": value.label_template,
        "start": value.start,
      }
    None => Json::null()
  }
  let cursor : DisplayRuns = { runs: info.runs, index: 0, }
  {
    "kind": "paragraph",
    "index": index,
    "outline": display_field(info.outline_level),
    "align": display_field(p.alignment),
    "before": display_field(p.spacing_before_twips),
    "after": display_field(p.spacing_after_twips),
    "left": display_field(p.left_indent_twips),
    "right": display_field(p.right_indent_twips),
    "first": display_field(p.first_line_twips),
    "hanging": display_field(p.hanging_twips),
    "line": display_field(p.line_twips),
    "rule": display_field(p.line_rule),
    "list": list,
    "children": self.inline_nodes(el, cursor),
  }
}

///|
priv struct DisplayRuns {
  runs : Array[RunMetadata]
  mut index : Int32
}

///|
fn DisplayRuns::skip(self : DisplayRuns, el : @xml.Element) -> Unit {
  if el.local_name() == "r" {
    self.index += 1
    return
  }
  if el.local_name() != "pPr" {
    for node in el.child_elements() {
      self.skip(node)
    }
  }
}

///|
fn DisplayPart::inline_nodes(
  self : DisplayPart,
  el : @xml.Element,
  cursor : DisplayRuns,
) -> Array[Json] raise DocxError {
  let result : Array[Json] = []
  for node in el.child_elements() {
    self.state.consume()
    match node.local_name() {
      "pPr" => ()
      "del" | "moveFrom" | "Fallback" => cursor.skip(node)
      "oMath" => {
        cursor.skip(node)
        result.push({ "kind": "math", "formula": display_math(node) })
      }
      "bookmarkStart" =>
        result.push({
          "kind": "bookmark",
          "name": display_field(node.attribute("name")),
        })
      "hyperlink" => {
        let href = if node.attribute("anchor") is Some(name) {
          "#" + name
        } else if self.links.get(node.attribute("id").unwrap_or(""))
          is Some(rel) &&
          rel.external &&
          rel.relationship_type.has_suffix("/hyperlink") &&
          (
            rel.target.to_lower().has_prefix("https://") ||
            rel.target.to_lower().has_prefix("http://") ||
            rel.target.to_lower().has_prefix("mailto:")
          ) {
          rel.target
        } else {
          ""
        }
        result.push({
          "kind": "link",
          "href": href,
          "children": self.inline_nodes(node, cursor),
        })
      }
      "r" => {
        guard cursor.runs.get(cursor.index) is Some(style) else {
          raise InvalidDocument("Run style mismatch")
        }
        cursor.index += 1
        let pr = node.first_child("rPr")
        if child(pr, "vanish") is Some(hidden) &&
          !(hidden.attribute("val") is Some("0" | "false" | "off")) {
          continue
        }
        let content : Array[Json] = []
        for item in node.child_elements() {
          self.state.consume()
          match item.local_name() {
            "t" => content.push(Json::string(item.text_content()))
            "br" | "cr" => content.push("\n")
            "tab" => content.push("\t")
            "noBreakHyphen" => content.push("‑")
            "softHyphen" => content.push("\u00AD")
            "drawing" | "pict" => content.push(self.picture(item))
            "AlternateContent" => {
              // Office can pair a newer drawing with a VML raster fallback.
              // Choose one locally readable representation, never both.
              let mut picked : Json? = None
              for candidate in item.child_elements() {
                let view = self.picture(candidate)
                picked = Some(view)
                if view is { "kind": "image", .. } {
                  break
                }
              }
              if picked is Some(visible) {
                content.push(visible)
              }
            }
            "footnoteReference" | "endnoteReference" => {
              let key = if item.local_name() == "footnoteReference" {
                "footnote-"
              } else {
                "endnote-"
              }
              content.push({
                "kind": "reference",
                "key": key + item.attribute("id").unwrap_or(""),
              })
            }
            _ => ()
          }
        }
        if !content.is_empty() {
          result.push({
            "kind": "run",
            "bold": style.bold,
            "italic": style.italic,
            "underline": style.underline,
            "strike": style.strike,
            "size": display_field(style.font_size_half_points),
            "font": display_field(style.font_ascii),
            "east": display_field(style.font_east_asia),
            "color": display_field(style.color),
            "highlight": display_field(style.highlight),
            "shade": display_field(string_attr(child(pr, "shd"), "fill")),
            "vertical": display_field(
              string_attr(child(pr, "vertAlign"), "val"),
            ),
            "children": content,
          })
        }
      }
      _ => result.append(self.inline_nodes(node, cursor))
    }
  }
  result
}
