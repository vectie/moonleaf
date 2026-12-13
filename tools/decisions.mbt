///|
#derive(Eq)
priv enum Kind {
  Selection
  Rebase
  Merge
}

///|
priv struct Review {
  kind : Kind
  sheet : Sheet
  manifest : Json
  rows : Array[Array[String]]
}

///|
fn selections(raw : Bytes, parent : Proposal) -> Review raise {
  let rows = [
    ["change_id", "key_json", "column", "before", "after", "decision"],
  ]
  for change in parent.edits {
    rows.push([
      "change-" + four(rows.length()),
      change.id,
      change.column,
      change.before,
      change.after,
      "",
    ])
  }
  let manifest : Json = {
    "format": "moonleaf.review-selection.v1",
    "source_sha256": digest(raw),
    "parent_plan_sha256": digest(encode(parent.plan)),
    "parent_recipe_sha256": digest(parent.recipe),
    "changes": parent.edits.length(),
    "diagnostics": Json(review_selection_limits()),
  }
  { kind: Selection, sheet: parent.sheet, manifest, rows, }
}

///|
fn rebase(raw : Bytes, parent : Proposal, current : Bytes) -> Review raise {
  let sheet = sheet(
    current,
    parent.sheet.fmt,
    get(parent.sheet.manifest, "selection"),
  )
  let source = parse(sheet.baseline, sheet.fmt)
  let keyed = index(source, sheet.keys)
  let rows = [
    [
      "change_id", "key_json", "column", "original", "reviewed", "current", "status",
      "decision",
    ],
  ]
  let counts = {
    "ready": 0,
    "already_applied": 0,
    "conflict": 0,
    "missing_row": 0,
  }
  for change in parent.edits {
    let (value, status, choice) = match keyed.get(change.id) {
      None => ("", "missing_row", "")
      Some(row) => {
        let value = row[source[0].search(change.column).unwrap()]
        if value == change.before {
          (value, "ready", "use-reviewed")
        } else if value == change.after {
          (value, "already_applied", "keep-current")
        } else {
          (value, "conflict", "")
        }
      }
    }
    counts[status] = counts[status] + 1
    rows.push([
      "change-" + four(rows.length()),
      change.id,
      change.column,
      change.before,
      change.after,
      value,
      status,
      choice,
    ])
  }
  let manifest : Json = {
    "format": "moonleaf.review-rebase.v1",
    "input_format": sheet.fmt,
    "original_sha256": digest(raw),
    "current_sha256": digest(current),
    "parent_plan_sha256": digest(encode(parent.plan)),
    "parent_recipe_sha256": digest(parent.recipe),
    "current_manifest_sha256": digest(encode(sheet.manifest)),
    "changes": rows.length() - 1,
    "counts": Json(counts),
    "diagnostics": Json(review_rebase_limits()),
  }
  { kind: Rebase, sheet, manifest, rows, }
}

///|
fn changes(parent : Proposal) -> Map[(String, String), String] {
  let values = Map([])
  for change in parent.edits {
    values[(change.id, change.column)] = change.after
  }
  values
}

///|
fn merge(raw : Bytes, left : Proposal, right : Proposal) -> Review raise {
  guard left.sheet.fmt == right.sheet.fmt && left.sheet.keys == right.sheet.keys else {
    fail("proposals need the same delimiter and ordered keys")
  }
  let keys = left.sheet.keys
  let fmt = left.sheet.fmt
  let source = parse(raw, fmt)
  let union = Set(left.sheet.edits + right.sheet.edits)
  let editable = source[0].filter(name => union.contains(name))
  let sheet = sheet(raw, fmt, {
    "key_columns": Json(keys),
    "edit_columns": Json(editable),
  })
  let rows = [
    [
      "change_id", "key_json", "column", "original", "left_present", "left", "right_present",
      "right", "status", "decision",
    ],
  ]
  let counts = { "left_only": 0, "right_only": 0, "agreed": 0, "conflict": 0 }
  let a = changes(left)
  let b = changes(right)
  let columns = positions(source[0], editable)
  for id, row in index(source, keys) {
    for i, col in editable {
      let first = a.get((id, col))
      let second = b.get((id, col))
      let (status, decision) = match (first, second) {
        (None, None) => continue
        (None, _) => ("right_only", "right")
        (_, None) => ("left_only", "left")
        _ if first == second => ("agreed", "left")
        _ => ("conflict", "")
      }
      counts[status] = counts[status] + 1
      rows.push([
        "change-" + four(rows.length()),
        id,
        col,
        row[columns[i]],
        if first is Some(_) {
          "yes"
        } else {
          "no"
        },
        first.unwrap_or(""),
        if second is Some(_) {
          "yes"
        } else {
          "no"
        },
        second.unwrap_or(""),
        status,
        decision,
      ])
    }
  }
  let manifest : Json = {
    "format": "moonleaf.review-merge.v1",
    "input_format": fmt,
    "source_sha256": digest(raw),
    "key_columns": Json(keys),
    "left_plan_sha256": digest(encode(left.plan)),
    "left_recipe_sha256": digest(left.recipe),
    "right_plan_sha256": digest(encode(right.plan)),
    "right_recipe_sha256": digest(right.recipe),
    "merged_manifest_sha256": digest(encode(sheet.manifest)),
    "changes": rows.length() - 1,
    "counts": Json(counts),
    "diagnostics": Json(review_merge_limits()),
  }
  { kind: Merge, sheet, manifest, rows, }
}

///|
fn decisions(review : Review, data : Bytes) -> Array[String] raise {
  let rows = parse(data, "csv")
  let expected = review.rows
  guard Set(rows[0]) == Set(expected[0]) && rows.length() == expected.length() else {
    fail("retain every decision column and change")
  }
  let keyed = index(rows, ["change_id"])
  let order = positions(rows[0], expected[0])
  let result = []
  for row in expected[1:] {
    guard keyed.get(key([row[0]])) is Some(observed) else {
      fail("missing change")
    }
    let last = order.length() - 1
    for i in 0..<last {
      guard observed[order[i]] == row[i] else {
        fail("edit only decision in " + row[0])
      }
    }
    let choice = observed[order[last]]
    guard (match review.kind {
      Selection => choice == "accept" || choice == "reject"
      Rebase =>
        choice == "keep-current" ||
        (choice == "use-reviewed" && row[6] != "missing_row")
      Merge =>
        choice == "original" ||
        (choice == "left" && row[4] == "yes") ||
        (choice == "right" && row[6] == "yes")
    }) else {
      fail("missing or invalid decision for " + row[0])
    }
    result.push(choice)
  }
  result
}

///|
fn resolve(
  raw : Bytes,
  review : Review,
  data : Bytes,
) -> (Proposal?, Json, String) raise {
  let choices = decisions(review, data)
  let scope = review.sheet
  let rows = parse(scope.baseline, scope.fmt)
  let keyed = index(rows, scope.keys)
  let records : Array[Json] = []
  let mut changed = 0
  for i, choice in choices {
    let row = review.rows[i + 1]
    let next = match choice {
      "accept" | "use-reviewed" => Some(row[4])
      "left" => Some(row[5])
      "right" => Some(row[7])
      _ => None
    }
    if next is Some(value) {
      guard keyed.get(row[1]) is Some(target) &&
        rows[0].search(row[2]) is Some(col) else {
        fail("missing source cell")
      }
      if target[col] != value {
        target[col] = value
        changed += 1
      }
    }
    if review.kind == Selection {
      records.push({ "change_id": row[0], "decision": choice })
    } else {
      records.push({
        "change_id": row[0],
        "status": row[row.length() - 2],
        "decision": choice,
      })
    }
  }
  let selected = if changed > 0 {
    Some(propose(raw, scope, serialize(rows, scope.fmt)))
  } else {
    None
  }
  let hash = match selected {
    Some(p) => Json(digest(p.recipe))
    None => Json::null()
  }
  let result = if changed > 0 {
    "proposal_created"
  } else {
    "no_changes_no_copy_needed"
  }
  let m = review.manifest
  let report : Json = match review.kind {
    Selection =>
      {
        "format": "moonleaf.review-selection-result.v1",
        "source_sha256": digest(raw),
        "parent_plan_sha256": get(m, "parent_plan_sha256"),
        "parent_recipe_sha256": get(m, "parent_recipe_sha256"),
        "decision_sheet_sha256": digest(data),
        "accepted_cells": changed,
        "rejected_cells": choices.length() - changed,
        "result": if changed > 0 {
          result
        } else {
          "all_rejected_no_copy_needed"
        },
        "selected_recipe_sha256": hash,
        "choices": Json(records),
        "diagnostics": Json(review_selection_limits()),
      }
    Rebase => {
      let used = choices.filter(c => c == "use-reviewed").length()
      {
        "format": "moonleaf.review-rebase-result.v1",
        "original_sha256": get(m, "original_sha256"),
        "current_sha256": digest(raw),
        "parent_plan_sha256": get(m, "parent_plan_sha256"),
        "parent_recipe_sha256": get(m, "parent_recipe_sha256"),
        "review_manifest_sha256": digest(encode(m)),
        "decision_sheet_sha256": digest(data),
        "classification_counts": get(m, "counts"),
        "changed_cells": changed,
        "use_reviewed_choices": used,
        "keep_current_choices": choices.length() - used,
        "result": result,
        "rebased_recipe_sha256": hash,
        "choices": Json(records),
        "diagnostics": Json(review_rebase_limits()),
      }
    }
    Merge =>
      {
        "format": "moonleaf.review-merge-result.v1",
        "source_sha256": digest(raw),
        "left_plan_sha256": get(m, "left_plan_sha256"),
        "left_recipe_sha256": get(m, "left_recipe_sha256"),
        "right_plan_sha256": get(m, "right_plan_sha256"),
        "right_recipe_sha256": get(m, "right_recipe_sha256"),
        "review_manifest_sha256": digest(encode(m)),
        "decision_sheet_sha256": digest(data),
        "classification_counts": get(m, "counts"),
        "changed_cells": changed,
        "kept_original_cells": choices.length() - changed,
        "result": result,
        "merged_recipe_sha256": hash,
        "choices": Json(records),
        "diagnostics": Json(review_merge_limits()),
      }
  }
  (
    selected,
    report,
    match review.kind {
      Selection => "selection.json"
      Rebase => "rebase.json"
      Merge => "merge.json"
    },
  )
}

///|
async fn review(
  kind : Kind,
  source : String,
  parent : String,
  other : String,
  dir : String?,
  dest : String,
) -> Json {
  let raw = read(source)
  let left = frozen(raw, parent)
  let current = if kind == Rebase { read(other) } else { raw }
  let expected = match kind {
    Selection => selections(raw, left)
    Merge => merge(raw, left, frozen(raw, other))
    Rebase => rebase(raw, left, current)
  }
  let baseline = serialize(expected.rows, "csv")
  let (proposal, report, filename, data) = match dir {
    None => (None, expected.manifest, "manifest.json", baseline)
    Some(path) => {
      let received = message(read(path + "/manifest.json"))
      guard matches_manifest(received, expected.manifest) else {
        fail("review belongs to different inputs")
      }
      let data = read(path + "/decisions.csv")
      let (proposal, report, file) = resolve(
        current,
        { ..expected, manifest: received, },
        data,
      )
      (proposal, report, file, data)
    }
  }
  stable(source, raw)
  if kind == Rebase {
    stable(other, current)
  }
  let doc = encode(report)
  workspace(dest)
  write_new(dest + "/" + filename, doc)
  write_new(dest + "/decisions.csv", data)
  if proposal is Some(p) {
    save(dest, p)
  }
  if dir is None && report is Object(fields) {
    fields["next"] = Json(
      "Complete decisions.csv and prepare a fresh proposal directory.",
    )
  }
  report
}
