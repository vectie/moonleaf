///|
fn display_descendant(node : @xml.Element, name : String) -> @xml.Element? {
  if node.local_name() == name {
    return Some(node)
  }
  for el in node.child_elements() {
    if display_descendant(el, name) is Some(found) {
      return Some(found)
    }
  }
  None
}

///|
fn DisplayPart::picture(self : DisplayPart, el : @xml.Element) -> Json {
  let blip = display_descendant(el, "blip")
  let legacy = display_descendant(el, "imagedata")
  let id = prefer(string_attr(blip, "embed"), string_attr(legacy, "id")).unwrap_or(
    "",
  )
  let name = display_descendant(el, "docPr")
  let alt = prefer(string_attr(name, "descr"), string_attr(name, "name")).unwrap_or(
    "",
  )
  let unavailable : Json = { "kind": "unavailable", "alt": alt }
  guard self.links.get(id) is Some(rel) &&
    !rel.external &&
    rel.relationship_type.has_suffix("/image") else {
    return unavailable
  }
  let path = @opc.resolve_target(self.source, rel.target) catch {
    _ => return unavailable
  }
  if !self.state.images.contains(path) {
    guard self.state.pkg.part(path) is Some(part) else { return unavailable }
    let bytes = Bytes::from_array(part.content)
    let mime = match bytes {
      [0x89, 0x50, 0x4e, 0x47, 0x0d, 0x0a, 0x1a, 0x0a, ..] => "image/png"
      [0xff, 0xd8, 0xff, ..] => "image/jpeg"
      [0x47, 0x49, 0x46, 0x38, ..] => "image/gif"
      [0x42, 0x4d, ..] => "image/bmp"
      [0x52, 0x49, 0x46, 0x46, _, _, _, _, 0x57, 0x45, 0x42, 0x50, ..] =>
        "image/webp"
      _ => return unavailable
    }
    self.state.images[path] = { "type": mime, "bytes": @base64.encode(bytes) }
  }
  let xfrm = display_descendant(el, "xfrm")
  let extent = match display_descendant(el, "extent") {
    Some(node) => Some(node)
    None => child(xfrm, "ext")
  }
  let crop = display_descendant(el, "srcRect")
  {
    "kind": "image",
    "source": path,
    "alt": alt,
    "width": display_field(int_attr(extent, "cx")),
    "height": display_field(int_attr(extent, "cy")),
    "crop": [
      int_attr(crop, "l").unwrap_or(0),
      int_attr(crop, "t").unwrap_or(0),
      int_attr(crop, "r").unwrap_or(0),
      int_attr(crop, "b").unwrap_or(0),
    ],
    "rotation": int_attr(xfrm, "rot").unwrap_or(0),
    "flipH": string_attr(xfrm, "flipH") is Some("1" | "true"),
    "flipV": string_attr(xfrm, "flipV") is Some("1" | "true"),
  }
}

///|
/// Keep equation operands and scripts separate. Word property bags are never
/// HTML attributes, and field instructions are never executed.
fn display_math(el : @xml.Element) -> Json {
  let kind = el.local_name()
  if kind == "t" {
    return { "kind": "text", "text": el.text_content() }
  }
  let children : Array[Json] = []
  let pr = el.first_child(kind + "Pr")
  for node in el.child_elements() {
    if !node.local_name().has_suffix("Pr") {
      children.push(display_math(node))
    }
  }
  {
    "kind": kind,
    "children": children,
    "operator": display_field(string_attr(child(pr, "chr"), "val")),
    "open": display_field(string_attr(child(pr, "begChr"), "val")),
    "close": display_field(string_attr(child(pr, "endChr"), "val")),
  }
}
