///|
priv struct Edit {
  id : String
  column : String
  before : String
  after : String
}

///|
priv struct Sheet {
  fmt : String
  keys : Array[String]
  edits : Array[String]
  manifest : Json
  baseline : Bytes
}

///|
priv struct Proposal {
  sheet : Sheet
  input : Bytes
  edits : Array[Edit]
  plan : Json
  recipe : Bytes
  copy : Bytes
}

///|
fn recipe(keys : Array[String], edits : Array[Edit]) -> Bytes raise {
  guard !edits.is_empty() && edits.length() <= 1000 else {
    fail("expected 1 to 1000 cell changes")
  }
  let records : Array[Json] = []
  for change in edits {
    records.push({
      "key": @json.parse(change.id),
      "column": change.column,
      "before": { "type": "text", "value": change.before },
      "after": { "type": "text", "value": change.after },
    })
  }
  let data = encode({ "key_columns": Json(keys), "edits": Json(records) })
  guard @utf8.decode(data).length() <= 1048576 else {
    fail("correction recipe too large")
  }
  data
}

///|
fn sheet(raw : Bytes, fmt : String, scope : Json) -> Sheet raise {
  fields(scope, 2)
  let keys = names(get(scope, "key_columns"), 32)
  let edits = names(get(scope, "edit_columns"), 128)
  let rows = parse(raw, fmt)
  ignore(index(rows, keys))
  let selected = keys + edits
  guard selected.length() == Set(selected).length() else {
    fail("key columns are read-only")
  }
  let cols = positions(rows[0], selected)
  let baseline = serialize(rows.map(row => cols.map(i => row[i])), fmt)
  let manifest : Json = {
    "format": "moonleaf.review-sheet.v1",
    "input_format": fmt,
    "source_sha256": digest(raw),
    "baseline_sheet_sha256": digest(baseline),
    "selection": scope,
    "source_columns": Json(rows[0]),
    "rows": rows.length() - 1,
    "diagnostics": Json(review_sheet_limits()),
  }
  { fmt, keys, edits, manifest, baseline, }
}

///|
fn bound_sheet(raw : Bytes, manifest : Json) -> Sheet raise {
  let original = sheet(raw, format(manifest), get(manifest, "selection"))
  guard original.manifest == manifest else {
    fail("source, manifest or scope changed")
  }
  original
}

///|
fn propose(raw : Bytes, sheet : Sheet, input : Bytes) -> Proposal raise {
  let rows = parse(raw, sheet.fmt)
  let changed = parse(input, sheet.fmt)
  guard Set(changed[0]) == Set(sheet.keys + sheet.edits) else {
    fail("edited column set changed")
  }
  let source = index(rows, sheet.keys)
  let reviewed = index(changed, sheet.keys)
  guard source.length() == reviewed.length() else { fail("row count changed") }
  let original_cols = positions(rows[0], sheet.edits)
  let edited_cols = positions(changed[0], sheet.edits)
  let edits = []
  let mut count = 0
  for id, row in source {
    guard reviewed.get(id) is Some(updated) else { fail("stable-key mismatch") }
    let size = edits.length()
    for i, column in sheet.edits {
      let before = row[original_cols[i]]
      let after = updated[edited_cols[i]]
      if before != after {
        guard edits.length() < 1000 else { fail("more than 1000 changes") }
        edits.push(Edit::{ id, column, before, after, })
        row[original_cols[i]] = after
      }
    }
    if edits.length() != size {
      count += 1
    }
  }
  let recipe = recipe(sheet.keys, edits)
  let copy = serialize(rows, sheet.fmt)
  let plan : Json = {
    "format": "moonleaf.review-sheet-plan.v1",
    "input_format": sheet.fmt,
    "source_sha256": digest(raw),
    "manifest_sha256": digest(encode(sheet.manifest)),
    "edited_sheet_sha256": digest(input),
    "recipe_sha256": digest(recipe),
    "copy_sha256": digest(copy),
    "rows": rows.length() - 1,
    "changed_rows": count,
    "changed_cells": edits.length(),
    "edit_columns": Json(sheet.edits),
    "diagnostics": Json(review_sheet_limits()),
  }
  { sheet, input, edits, plan, recipe, copy, }
}

///|
async fn save(dir : String, proposal : Proposal) -> Unit {
  write_new(dir + "/manifest.json", encode(proposal.sheet.manifest))
  write_new(dir + "/edited-sheet.txt", proposal.input)
  write_new(dir + "/corrections.json", proposal.recipe)
  write_new(dir + "/plan.json", encode(proposal.plan))
}

///|
async fn frozen(raw : Bytes, path : String) -> Proposal {
  let manifest = message(read(path + "/manifest.json"))
  let result = propose(
    raw,
    bound_sheet(raw, manifest),
    read(path + "/edited-sheet.txt"),
  )
  guard message(read(path + "/plan.json")) == result.plan &&
    read(path + "/corrections.json") == result.recipe else {
    fail("proposal or recipe changed")
  }
  result
}

///|
async fn apply(source : String, dir : String, dest : String) -> Json {
  let raw = read(source)
  let parent = frozen(raw, dir)
  publish(source, raw, dest, parent.copy, parent.sheet.fmt)
  {
    "format": "moonleaf.review-sheet-copy-receipt.v1",
    "source_sha256": digest(raw),
    "copy_sha256": digest(parent.copy),
    "edited_sheet_sha256": digest(parent.input),
    "recipe_sha256": digest(parent.recipe),
    "changed_rows": get(parent.plan, "changed_rows"),
    "changed_cells": parent.edits.length(),
    "text_values_reopened": true,
    "render_verified": false,
    "diagnostics": Json(review_sheet_limits()),
  }
}

///|
fn batch(
  raw : Bytes,
  fmt : String,
  scope : Json,
) -> (Sheet, Json, Bytes, Array[String]) raise {
  fields(scope, 4)
  let ordinary = sheet(raw, fmt, {
    "key_columns": get(scope, "key_columns"),
    "edit_columns": get(scope, "edit_columns"),
  })
  let context = names(get(scope, "context_columns"), 128, empty=true)
  let columns = ordinary.keys + context + ordinary.edits
  guard Set(columns).length() == columns.length() else {
    fail("overlapping key, context or edit scope")
  }
  guard get(scope, "row_keys") is Array(wanted) &&
    !wanted.is_empty() &&
    wanted.length() <= 9999 else {
    fail("explicit row keys required")
  }
  let selected = Set([])
  for row in wanted {
    let values : Array[String] = @json.from_json(row)
    guard values.length() == ordinary.keys.length() &&
      !selected.contains(key(values)) else {
      fail("invalid or repeated row key")
    }
    selected.insert(key(values))
  }
  let rows = parse(raw, fmt)
  let cols = positions(rows[0], columns)
  let projection = [columns]
  for id, row in index(rows, ordinary.keys) {
    if selected.contains(id) {
      projection.push(cols.map(i => row[i]))
    }
  }
  guard selected.length() == projection.length() - 1 else {
    fail("unknown selected key")
  }
  let bytes = serialize(projection, fmt)
  let manifest : Json = {
    "format": "moonleaf.review-batch.v1",
    "input_format": fmt,
    "source_sha256": digest(raw),
    "baseline_batch_sha256": digest(bytes),
    "selection": scope,
    "selected_rows": selected.length(),
    "source_rows": rows.length() - 1,
    "diagnostics": Json(review_batch_limits()),
  }
  (ordinary, manifest, bytes, context)
}

///|
async fn export_sheet(
  source : String,
  fmt : String,
  scope_path : String,
  dest : String,
  scoped : Bool,
) -> Json {
  let raw = read(source)
  let scope = message(read(scope_path))
  let (manifest, output) = if scoped {
    let (_, m, b, _) = batch(raw, fmt, scope)
    (m, b)
  } else {
    let result = sheet(raw, fmt, scope)
    (result.manifest, result.baseline)
  }
  let doc = encode(manifest)
  stable(source, raw)
  workspace(dest)
  write_new(dest + "/manifest.json", doc)
  write_new(dest + "/editable." + fmt, output)
  if scoped {
    guard manifest is Object(fields) else { fail("invalid manifest") }
    fields["editable_file"] = Json("editable." + fmt)
    fields["next"] = Json(
      "Edit only declared edit_columns, then batch-propose against the retained source.",
    )
    Json(fields)
  } else {
    {
      "source_sha256": digest(raw),
      "rows": get(manifest, "rows"),
      "key_columns": get(scope, "key_columns"),
      "edit_columns": get(scope, "edit_columns"),
      "editable_file": "editable." + fmt,
      "diagnostics": Json(review_sheet_limits()),
    }
  }
}

///|
fn batch_proposal(
  raw : Bytes,
  manifest : Json,
  input : Bytes,
) -> (Proposal, Json) raise {
  let fmt = format(manifest)
  let (sheet, expected, original, context) = batch(
    raw,
    fmt,
    get(manifest, "selection"),
  )
  guard matches_manifest(manifest, expected) else {
    fail("batch source or scope changed")
  }
  let baseline = parse(original, fmt)
  let reviewed = parse(input, fmt)
  guard Set(baseline[0]) == Set(reviewed[0]) &&
    baseline.length() == reviewed.length() else {
    fail("batch membership or column set changed")
  }
  let changed = index(reviewed, sheet.keys)
  let rows = parse(sheet.baseline, fmt)
  let full = index(rows, sheet.keys)
  let left = positions(baseline[0], context)
  let right = positions(reviewed[0], context)
  let edits = positions(reviewed[0], sheet.edits)
  for id, row in index(baseline, sheet.keys) {
    guard changed.get(id) is Some(accepted) &&
      left.map(i => row[i]) == right.map(i => accepted[i]) else {
      fail("batch key or context changed")
    }
    for i, c in edits {
      full[id][sheet.keys.length() + i] = accepted[c]
    }
  }
  let proposal = propose(raw, sheet, serialize(rows, fmt))
  let receipt : Json = {
    "format": "moonleaf.review-batch-result.v1",
    "source_sha256": digest(raw),
    "batch_manifest_sha256": digest(encode(manifest)),
    "edited_batch_sha256": digest(input),
    "selected_rows": get(manifest, "selected_rows"),
    "source_rows": get(manifest, "source_rows"),
    "changed_rows": get(proposal.plan, "changed_rows"),
    "changed_cells": proposal.edits.length(),
    "recipe_sha256": digest(proposal.recipe),
    "diagnostics": Json(review_batch_limits()),
  }
  (proposal, receipt)
}

///|
async fn freeze(
  source : String,
  path : String,
  dest : String,
  scoped : Bool,
) -> Json {
  let raw = read(source)
  let manifest = message(read(path + "/manifest.json"))
  let input = read(path + "/editable." + format(manifest))
  let (proposal, result) = if scoped {
    batch_proposal(raw, manifest, input)
  } else {
    let p = propose(raw, bound_sheet(raw, manifest), input)
    (p, p.plan)
  }
  stable(source, raw)
  workspace(dest)
  if scoped {
    write_new(dest + "/batch.json", encode(result))
    write_new(dest + "/batch-manifest.json", encode(manifest))
    write_new(dest + "/edited-batch.txt", input)
  }
  save(dest, proposal)
  result
}
