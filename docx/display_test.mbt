///|
test "display preserves runs, structures and authored content without loading links" {
  let pkg : @opc.Package = { parts: [], }
  let pkg = pkg
    .replace_text(
      "word/document.xml",
      (
        #|<w:document xmlns:w="urn:w" xmlns:a="urn:a" xmlns:r="urn:r" xmlns:m="urn:m"><w:body>
        #|<w:p><w:pPr><w:pStyle w:val="H"/></w:pPr><w:r><w:t>Title</w:t></w:r></w:p>
        #|<w:p><w:r><w:instrText>DO NOT DISPLAY</w:instrText><w:t>Cached</w:t><w:footnoteReference w:id="12"/></w:r></w:p>
        #|<w:tbl><w:tr><w:tc><w:tcPr><w:gridSpan w:val="2"/></w:tcPr><w:p>
        #|<w:r><w:drawing><a:blip r:embed="i"/></w:drawing></w:r>
        #|<w:r><w:drawing><a:blip r:link="x"/></w:drawing></w:r>
        #|<m:oMath><m:f><m:num><m:r><m:t>a</m:t></m:r></m:num><m:den><m:r><m:t>b</m:t></m:r></m:den></m:f></m:oMath>
        #|<w:r><w:rPr><w:i/></w:rPr><w:t>Figure</w:t></w:r></w:p></w:tc></w:tr></w:tbl>
        #|</w:body></w:document>
      ),
    )
    .replace_text(
      "word/styles.xml",
      (
        #|<w:styles xmlns:w="urn:w"><w:style w:styleId="H" w:type="paragraph"><w:pPr><w:outlineLvl w:val="0"/></w:pPr><w:rPr><w:b/></w:rPr></w:style></w:styles>
      ),
    )
    .replace_text(
      "word/footnotes.xml",
      (
        #|<w:footnotes xmlns:w="urn:w"><w:footnote w:id="12"><w:p><w:r><w:t>Note</w:t></w:r></w:p></w:footnote></w:footnotes>
      ),
    )
    .replace_text(
      "word/_rels/document.xml.rels",
      (
        #|<Relationships><Relationship Id="i" Type="urn:doc/image" Target="media/a.png"/><Relationship Id="x" Type="urn:doc/image" Target="https://invalid.invalid" TargetMode="External"/></Relationships>
      ),
    )
    .replace_part("word/media/a.png", b"\x89PNG\r\n\x1a\n".to_fixedarray())
  let display = @docx.display_document(pkg)
  guard display
    is {
      "blocks": [title, cached, table],
      "notes": { "footnote-12": [_], .. },
      "images": { "word/media/a.png": { "type": "image/png", .. }, .. },
      ..
    } else {
    fail("unexpected shape")
  }
  guard title is { "outline": 0, "children": [{ "bold": true, .. }], .. } else {
    fail(title.stringify())
  }
  assert_true(
    cached
    is {
      "children": [{ "children": ["Cached", { "key": "footnote-12", .. }], .. }],
      ..
    },
  )
  guard table
    is {
      "children": [
        {
          "children": [
            {
              "span": 2,
              "children": [{ "index": 2, "children": parts, .. }],
              ..
            },
          ],
          ..
        },
      ],
      ..
    } else {
    fail("table lost its source indices")
  }
  assert_true(
    parts
    is [
      _,
      { "children": [{ "kind": "unavailable", .. }], .. },
      { "kind": "math", .. },
      { "italic": true, .. },
    ],
  )
  let encoded = display.stringify()
  assert_false(encoded.contains("DO NOT DISPLAY"))
  assert_false(encoded.contains("invalid.invalid"))
}

///|
test "alternate content selects one local picture and preserves crop, transforms and hidden text policy" {
  let pkg : @opc.Package = { parts: [], }
  let display = @docx.display_document(
    pkg
    .replace_text(
      "word/document.xml",
      (
        #|<document><body><p>
        #|<r><rPr><vanish/></rPr><t>Hidden</t></r>
        #|<r><AlternateContent><Choice><drawing><blip embed="none"/></drawing></Choice>
        #|<Fallback><drawing><blip embed="i"/><srcRect l="10000" b="5000"/>
        #|<xfrm flipH="1" rot="900000"><ext cx="30000" cy="50000"/></xfrm></drawing></Fallback></AlternateContent></r>
        #|<r><rPr><vanish val="false"/></rPr><t>Visible</t></r>
        #|</p></body></document>
      ),
    )
    .replace_text(
      "word/_rels/document.xml.rels",
      (
        #|<Relationships><Relationship Id="i" Type="urn:doc/image" Target="media/img.png"/></Relationships>
      ),
    )
    .replace_part("word/media/img.png", b"\x89PNG\r\n\x1a\n".to_fixedarray()),
  )
  assert_true(
    display
    is {
      "blocks": [
        {
          "children": [
            {
              "children": [
                {
                  "kind": "image",
                  "width": 30000,
                  "height": 50000,
                  "flipH": true,
                  "rotation": 900000,
                  "crop": [10000, 0, 0, 5000],
                  ..
                },
              ],
              ..
            },
            { "children": ["Visible"], .. },
          ],
          ..
        },
      ],
      ..
    },
  )
}
