///|
fn pseudonym_plan(
  raw : Bytes,
  fmt : String,
  policy : Json,
) -> (Json, Bytes, Bytes) raise {
  fields(policy, 2)
  let keys = names(get(policy, "key_columns"), 32)
  let rows = parse(raw, fmt)
  let indexed = index(rows, keys)
  guard get(policy, "columns") is Array(rules) &&
    !rules.is_empty() &&
    rules.length() <= 128 else {
    fail("expected 1 to 128 column rules")
  }
  let seen = Set(keys)
  let edits = []
  let counts : Array[Json] = []
  for rule in rules {
    fields(rule, 3)
    let column = text(rule, "column")
    guard !seen.contains(column) && rows[0].search(column) is Some(c) else {
      fail("unknown, repeated or key-column redaction")
    }
    seen.insert(column)
    let mode = text(rule, "mode")
    let replacement = match mode {
      "mask" => {
        let value = text(rule, "value")
        guard value.length() <= 32768 else { fail("mask too long") }
        value
      }
      "pseudonym" => {
        let prefix = text(rule, "prefix")
        guard prefix.length() >= 1 &&
          prefix.length() <= 32 &&
          prefix[0] is ('A'..<='Z' | 'a'..<='z') &&
          prefix
          .iter()
          .all(c => c is ('A'..<='Z' | 'a'..<='z' | '0'..<='9' | '_' | '-')) else {
          fail("invalid pseudonym prefix")
        }
        prefix
      }
      _ => fail("expected mask or pseudonym mode")
    }
    let tokens : Map[String, String] = Map([])
    let mut changed = 0
    let start = edits.length()
    for id, row in indexed {
      let before = row[c]
      if before.is_empty() {
        continue
      }
      guard edits.length() < 1000 else { fail("more than 1000 target cells") }
      let after = if mode == "mask" {
        replacement
      } else {
        if !tokens.contains(before) {
          tokens[before] = replacement + four(tokens.length() + 1)
        }
        tokens[before]
      }
      edits.push(Edit::{ id, column, before, after, })
      if before != after {
        changed += 1
      }
      row[c] = after
    }
    counts.push({
      "column": column,
      "mode": mode,
      "target_cells": edits.length() - start,
      "changed_cells": changed,
      "distinct_tokens": if mode == "mask" {
        Json::null()
      } else {
        Json(tokens.length())
      },
    })
  }
  let data = recipe(keys, edits)
  let copy = serialize(rows, fmt)
  let plan : Json = {
    "format": "moonleaf.pseudonym-plan.v1",
    "input_format": fmt,
    "source_sha256": digest(raw),
    "recipe_sha256": digest(data),
    "copy_sha256": digest(copy),
    "policy": policy,
    "rows": rows.length() - 1,
    "columns": Json(rows[0]),
    "changes": Json(counts),
    "diagnostics": Json(pseudonymize_limits()),
  }
  (plan, data, copy)
}

///|
async fn plan(
  source : String,
  fmt : String,
  policy : String,
  dir : String,
) -> Json {
  let raw = read(source)
  let (result, data, _) = pseudonym_plan(raw, fmt, message(read(policy)))
  let encoded = encode(result)
  stable(source, raw)
  workspace(dir)
  write_new(dir + "/corrections.json", data)
  write_new(dir + "/plan.json", encoded)
  {
    "source_sha256": digest(raw),
    "rows": get(result, "rows"),
    "columns": get(result, "columns"),
    "changes": get(result, "changes"),
    "diagnostics": Json(pseudonymize_limits()),
  }
}

///|
async fn pseudonym_copy(source : String, dir : String, dest : String) -> Json {
  let raw = read(source)
  let stored = message(read(dir + "/plan.json"))
  let fmt = format(stored)
  let (result, data, copy) = pseudonym_plan(raw, fmt, get(stored, "policy"))
  guard result == stored && read(dir + "/corrections.json") == data else {
    fail("source, plan or recipe changed")
  }
  publish(source, raw, dest, copy, fmt)
  {
    "format": "moonleaf.pseudonym-copy-receipt.v1",
    "source_sha256": digest(raw),
    "copy_sha256": digest(copy),
    "recipe_sha256": digest(data),
    "rows": get(result, "rows"),
    "columns": get(result, "columns"),
    "text_values_reopened": true,
    "render_verified": false,
    "diagnostics": Json(pseudonymize_limits()),
  }
}
