///|
fn pdf_offset(value : Int32) -> String {
  let text = value.to_string()
  let output = StringBuilder()
  for _ in 0..<(10 - text.length()) {
    output.write_char('0')
  }
  output.write_string(text)
  output.to_string()
}

///|
fn text_fixture(content : String) -> FixedArray[Byte] {
  let objects = [
    "<< /Type /Catalog /Pages 2 0 R >>",
    "<< /Type /Pages /Kids [3 0 R] /Count 1 >>",
    "<< /Type /Page /Parent 2 0 R /MediaBox [0 0 612 792] /Resources << /Font << /F1 4 0 R /F2 6 0 R >> >> /Contents 5 0 R >>",
    "<< /Type /Font /Subtype /Type1 /BaseFont /Helvetica /Encoding /WinAnsiEncoding >>",
    "<< /Length \{content.length()} >>\nstream\n\{content}\nendstream",
    "<< /Type /Font /Subtype /Type1 /BaseFont /Helvetica /Encoding /MacRomanEncoding >>",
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
    output.write_string("\{pdf_offset(offset)} 00000 n \n")
  }
  output.write_string(
    "trailer\n<< /Size 7 /Root 1 0 R >>\nstartxref\n\{xref}\n%%EOF",
  )
  @utf8.encode(output.to_string()).to_fixedarray()
}

///|
test "extracts a simple PDF text stream" {
  let bytes = text_fixture(
    "BT /F1 12 Tf 100 700 Td (Revenue up 18 percent) Tj ET",
  )
  assert_true(@pdf_text.extract(bytes).contains("Revenue up 18 percent"))
}

///|
test "PDF q/Q restores the font decoder in both Markdown readers" {
  // Byte 0x80 denotes a euro in WinAnsi and A-diaeresis in MacRoman.
  // An unpatched workspace decodes the final text using the inner font.
  let control = text_fixture("BT /F2 12 Tf <80> Tj ET")
  assert_true(@pdf_text.extract(control).contains("Ä"))
  for position in ["", "100 700 Td"] {
    let source = text_fixture(
      "BT /F1 12 Tf ET q BT /F2 8 Tf ET Q BT \{position} <80> Tj ET",
    )
    let text = @pdf_text.extract(source)
    assert_true(text.contains("€"))
    assert_false(text.contains("Ä"))
  }
}
