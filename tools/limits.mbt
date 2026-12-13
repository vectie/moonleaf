///|
fn pseudonymize_limits() -> Array[String] {
  [
    "Pseudonymized data may remain identifiable; inspect every column before sharing.",
    "Sequential tokens preserve equality within one column and file, not across files.",
    "Keys and unselected fields remain unchanged and may identify people.", "CSV/TSV formula-looking strings remain text here but may execute in spreadsheet apps.",
    "Text-value reopen only; no MoonBit session, visual rendering, delivery or acceptance claim.",
  ]
}

///|
fn review_sheet_limits() -> Array[String] {
  [
    "All cells are literal text; no type inference, formula calculation or spreadsheet formatting.",
    "Review keys identify source rows; do not edit keys, add rows, remove rows or change the selected column set.",
    "Sheets, recipes and plans contain private source values; sharing remains the host responsibility.",
    "Hashes bind local snapshots; they do not authenticate a reviewer or record approval.",
    "Formula-looking strings may execute when opened in external spreadsheet applications.",
    "Text-value readback only; no MoonBit document-session, render, Office fidelity or delivery qualification.",
  ]
}

///|
fn review_selection_limits() -> Array[String] {
  [
    "Accept/reject choices are local user annotations, not authenticated approval.",
    "Source keys and before/after values are private; review before sharing.", "Only changes already in the frozen proposal can be accepted; edit the original review sheet to propose other values.",
    "All cells remain literal text; no formula calculation, rendering or Office qualification.",
  ]
}

///|
fn review_batch_limits() -> Array[String] {
  [
    "Only explicitly selected records and key, context and editable columns appear in the exported batch.",
    "Keys and context values are read-only on import; only declared editable columns can produce corrections.",
    "The resulting ordinary proposal and full-table copy include unselected source records; do not share them as a scoped batch.",
    "Selected keys, context and values may be private; the host owns permission, review and sharing.",
    "Hashes and local review files do not authenticate reviewers or establish approval, delivery or acceptance.",
    "Literal text only; formula-looking strings may execute in external spreadsheet applications.",
    "Text-value readback only; no MoonBit session, rendering, Office fidelity or host-linkage qualification.",
  ]
}

///|
fn review_merge_limits() -> Array[String] {
  [
    "Two local proposals must bind the same exact source bytes, delimiter and ordered key columns.",
    "Only conflicting proposed values require a new decision; other changes default to their proposed value.",
    "Local decisions and hashes do not authenticate reviewers or authorize sharing, delivery or acceptance.",
    "Source, review sheets and merged proposals contain private values; access and sharing belong to the host.",
    "All cells remain literal text; formula-looking strings may execute in external spreadsheet applications.",
    "Existing text copy readback only; no document-session, render, Office or host-linkage qualification.",
  ]
}

///|
fn review_rebase_limits() -> Array[String] {
  [
    "Exact caller-chosen keys identify rows; renamed keys appear missing and are never guessed or resurrected.",
    "Conflicts require an explicit local keep-current or use-reviewed decision; missing rows can only be kept absent.",
    "Original and current snapshots, proposals and decision sheets contain private values; sharing belongs to the host.",
    "Hashes and local decisions do not authenticate a reviewer, authorize an overwrite or record customer acceptance.",
    "All values are text; formula-looking strings may execute in external spreadsheet applications.",
    "Only the existing text-value copy readback is qualified; no MoonBit session, rendering or host linkage.",
  ]
}

///|
// V1 handoffs issued by the former host used the implementation's name in a
// single notice. Accept that exact prior notice only. The supplied manifest
// remains the one hashed by the receipt.
fn matches_manifest(actual : Json, expected : Json) -> Bool raise {
  if actual == expected {
    return true
  }
  let (now, prior) = match text(expected, "format") {
    "moonleaf.review-merge.v1" =>
      (
        "Existing text copy readback only; no document-session, render, Office or host-linkage qualification.",
        "Existing Python copy readback only; no document-session, render, Office or host-linkage qualification.",
      )
    "moonleaf.review-batch.v1" =>
      (
        "Text-value readback only; no MoonBit session, rendering, Office fidelity or host-linkage qualification.",
        "Python text-value readback only; no MoonBit session, rendering, Office fidelity or host-linkage qualification.",
      )
    "moonleaf.review-rebase.v1" =>
      (
        "Only the existing text-value copy readback is qualified; no MoonBit session, rendering or host linkage.",
        "Only the existing Python text-value copy readback is qualified; no MoonBit session, rendering or host linkage.",
      )
    _ => return false
  }
  guard expected is Object(fields) &&
    fields.get("diagnostics") is Some(Array(values)) else {
    return false
  }
  let copy = fields.copy()
  copy["diagnostics"] = Json(
    values.map(v => if v == Json(now) { Json(prior) } else { v }),
  )
  Json(copy) == actual
}
