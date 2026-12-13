///|
async fn example() -> (Bytes, Proposal) {
  let d = "kit/review-sheet/"
  let raw = read(d + "source.csv")
  let scope = sheet(raw, "csv", message(read(d + "selection.json")))
  assert_eq(scope.baseline, read(d + "exported.csv"))
  let parent = propose(raw, scope, read(d + "edited.csv"))
  assert_eq(parent.recipe, read(d + "corrections.json"))
  assert_eq(parent.copy, read(d + "copy.csv"))
  (raw, parent)
}

///|
async test "select by cell identity regardless of order and preserve private cells" {
  let (raw, parent) = example()
  let review = selections(raw, parent)
  let rows = parse(read("kit/review-selection/decisions.csv"), "csv")
  let reordered = [rows[0], rows[4], rows[1], rows[3], rows[2]]
  for row in reordered {
    row.rev_in_place()
  }
  let (chosen, _, _) = resolve(raw, review, serialize(reordered, "csv"))
  let result = parse(chosen.unwrap().copy, "csv")
  assert_eq(result[1], ["001", "Ada, A.", "pending", "keep, exactly"])
  assert_eq(result[2], ["002", "Bo", "open", "=1+1"])
  assert_eq(result[3], ["003", "Chen", "ready", "untouched"])
  reordered[1][1] = "retarget"
  assert_true(
    (Some(resolve(raw, review, serialize(reordered, "csv"))) catch {
      _ => None
    })
    is None,
  )
}

///|
async test "pending decisions refuse, all accepted preserve recipe, all rejected create no proposal" {
  let (raw, parent) = example()
  let review = selections(raw, parent)
  assert_true(
    (Some(resolve(raw, review, serialize(review.rows, "csv"))) catch {
      _ => None
    })
    is None,
  )
  let rows = parse(read("kit/review-selection/decisions.csv"), "csv")
  for row in rows[1:] {
    row[5] = "accept"
  }
  let (all, _, _) = resolve(raw, review, serialize(rows, "csv"))
  assert_eq(all.unwrap().recipe, parent.recipe)
  for row in rows[1:] {
    row[5] = "reject"
  }
  let (none, report, _) = resolve(raw, review, serialize(rows, "csv"))
  assert_true(none is None)
  assert_eq(text(report, "result"), "all_rejected_no_copy_needed")
}

///|
async test "rebase retains added columns, refuses resurrection and preserves prior application" {
  let (raw, parent) = example()
  let current = read("kit/review-rebase/current.csv")
  let review = rebase(raw, parent, current)
  assert_true(
    (Some(resolve(current, review, serialize(review.rows, "csv"))) catch {
      _ => None
    })
    is None,
  )
  let choices = read("kit/review-rebase/decisions.csv")
  let (rebased, _, _) = resolve(current, review, choices)
  assert_eq(rebased.unwrap().copy, read("kit/review-rebase/expected-copy.csv"))
  let rows = parse(choices, "csv")
  rows[4][7] = "use-reviewed"
  assert_true(
    (Some(resolve(current, review, serialize(rows, "csv"))) catch { _ => None })
    is None,
  )
  let applied = rebase(raw, parent, parent.copy)
  let (none, _, _) = resolve(
    parent.copy,
    applied,
    serialize(applied.rows, "csv"),
  )
  assert_true(none is None)
  let same = rebase(raw, parent, raw)
  let (restored, _, _) = resolve(raw, same, serialize(same.rows, "csv"))
  assert_eq(restored.unwrap().recipe, parent.recipe)
  assert_true(
    (Some(rebase(raw, parent, b"id,status\n001,A\n")) catch { _ => None })
    is None,
  )
}

///|
async test "merge retains unrelated columns, requires only conflicts, deduplicates edits" {
  let d = "kit/review-merge/"
  let raw = read(d + "source.csv")
  let parents = []
  for name in ["left", "right"] {
    let scope = sheet(raw, "csv", message(read(d + name + "-selection.json")))
    parents.push(propose(raw, scope, read(d + name + "-edited.csv")))
  }
  let merged = merge(raw, parents[0], parents[1])
  assert_true(
    (Some(resolve(raw, merged, serialize(merged.rows, "csv"))) catch {
      _ => None
    })
    is None,
  )
  let choices = read(d + "decisions.csv")
  let (result, _, _) = resolve(raw, merged, choices)
  assert_eq(result.unwrap().copy, read(d + "expected-copy.csv"))
  let rows = parse(choices, "csv")
  rows[1][9] = "right"
  assert_true(
    (Some(resolve(raw, merged, serialize(rows, "csv"))) catch { _ => None })
    is None,
  )
  for row in rows[1:] {
    row[9] = "original"
  }
  let (none, _, _) = resolve(raw, merged, serialize(rows, "csv"))
  assert_true(none is None)
  let same = merge(raw, parents[0], parents[0])
  assert_eq(same.rows.length(), parents[0].edits.length() + 1)
  let (dedup, _, _) = resolve(raw, same, serialize(same.rows, "csv"))
  assert_eq(dedup.unwrap().copy, parents[0].copy)
}

///|
async test "batch limits disclosure and requires explicit row membership and unchanged context" {
  let d = "docs/samples/review-batches/"
  let raw = read(d + "source.csv")
  let scope = message(read(d + "selection.json"))
  let (_, manifest, baseline, _) = batch(raw, "csv", scope)
  let rows = parse(baseline, "csv")
  assert_eq(rows, [
    ["id", "name", "status"],
    ["001", "Ada", "pending"],
    ["003", "Chen", "open"],
  ])
  let (parent, _) = batch_proposal(raw, manifest, read(d + "reviewed.csv"))
  assert_eq(
    parse(parent.copy, "csv"),
    parse(read(d + "expected-copy.csv"), "csv"),
  )
  for
    bad in [
      baseline, b"id,name,status\n001,Ada,test\n", b"id,name,status\n001,other,test\n003,Chen,test\n",
      b"id,name,status\n001,Ada,test\n002,Chen,test\n",
    ] {
    assert_true(
      (Some(batch_proposal(raw, manifest, bad)) catch { _ => None }) is None,
    )
  }
  for keys in [["001", "001"], ["999"], []] {
    let invalid : Json = {
      "key_columns": ["id"],
      "edit_columns": ["status"],
      "context_columns": [],
      "row_keys": Json(keys.map(k => [k])),
    }
    assert_true((Some(batch(raw, "csv", invalid)) catch { _ => None }) is None)
  }
}

///|
test "typed input is never inferred; exact text, CRLF, tabs, quotes, Unicode, empty values and composite keys" {
  let rows = [
    ["id", "part", "value", "note"],
    ["01", "a", "雪 😀", "line1\r\nline2"],
    ["01", "b", "雪 😀", "a\tb"],
    ["02", "a", "", "\"quote\""],
  ]
  let raw = serialize(rows, "tsv")
  assert_eq(readback(raw, "tsv"), rows)
  let scope = sheet(raw, "tsv", {
    "key_columns": ["id", "part"],
    "edit_columns": ["value"],
  })
  let edited = parse(scope.baseline, "tsv")
  edited[1][2] = "=1+1"
  edited[2][2] = ""
  let parent = propose(raw, scope, serialize(edited, "tsv"))
  let result = parse(parent.copy, "tsv")
  assert_eq(result[1], ["01", "a", "=1+1", "line1\r\nline2"])
  assert_eq(result[2], ["01", "b", "", "a\tb"])
  let policy : Json = {
    "key_columns": ["id", "part"],
    "columns": [{ "column": "value", "mode": "pseudonym", "prefix": "N-" }],
  }
  let (_, _, copy) = pseudonym_plan(raw, "tsv", policy)
  let masked = readback(copy, "tsv")
  assert_eq(masked[1][2], "N-0001")
  assert_eq(masked[2][2], "N-0001")
  assert_eq(masked[3][2], "")
}

///|
test "invalid quotes, repeated headers, keys, missing keys, wrong scope and empty changes refuse" {
  let scope : Json = { "key_columns": ["id"], "edit_columns": ["status"] }
  for
    raw in [
      b"id,status\n1,\"x", b"id,status\n1,ab\"c\n", b"id,status\n1\n", b"id,id\n1,x\n",
      b"id,status\n1,x\n1,y\n", b"id,status\n,x\n",
    ] {
    assert_true((Some(sheet(raw, "csv", scope)) catch { _ => None }) is None)
  }
  let raw = b"id,status,note\n1,x,s\n"
  let original = sheet(raw, "csv", scope)
  for
    bad in [
      original.baseline,
      b"id,status\n2,y\n",
      b"id,status,note\n1,y,s\n",
      b"id,status\n1,y\n2,y\n",
    ] {
    assert_true((Some(propose(raw, original, bad)) catch { _ => None }) is None)
  }
  assert_true((Some(message(b"{\"a\":1,\"a\":1}")) catch { _ => None }) is None)
  assert_true(
    (Some(sheet(raw, "csv", { "key_columns": ["id"], "edit_columns": ["id"] })) catch {
      _ => None
    })
    is None,
  )
  assert_true(
    (Some(bound_sheet(raw + b"\n", original.manifest)) catch { _ => None })
    is None,
  )
}

///|
test "actual change limit is 1000 and cannot be bypassed by a batch or mask" {
  let rows = [["id", "status"]]
  for i in 1..<=1001 {
    rows.push([i.to_string(), "pending"])
  }
  let raw = serialize(rows, "csv")
  let scope = sheet(raw, "csv", {
    "key_columns": ["id"],
    "edit_columns": ["status"],
  })
  let (_, manifest, _, _) = batch(raw, "csv", {
    "key_columns": ["id"],
    "context_columns": [],
    "edit_columns": ["status"],
    "row_keys": Json(rows[1:].to_owned().map(row => [row[0]])),
  })
  for row in rows[1:] {
    row[1] = "done"
  }
  let edited = serialize(rows, "csv")
  assert_true((Some(propose(raw, scope, edited)) catch { _ => None }) is None)
  assert_true(
    (Some(batch_proposal(raw, manifest, edited)) catch { _ => None }) is None,
  )
  assert_true(
    (Some(
      pseudonym_plan(raw, "csv", {
        "key_columns": ["id"],
        "columns": [{ "column": "status", "mode": "mask", "value": "" }],
      }),
    ) catch {
      _ => None
    })
    is None,
  )
  rows[1001][1] = "pending"
  assert_eq(propose(raw, scope, serialize(rows, "csv")).edits.length(), 1000)
}

///|
async test "fresh proposal is independent of working review; tampering, conflicts, input drift fail closed" {
  let (raw, p) = example()
  let d = @fs.tmpdir(prefix="moonleaf-review")
  defer @fs.rmdir(d, recursive=true)
  let src = d + "/source.csv"
  write_new(src, raw)
  ignore(
    export_sheet(
      src,
      "csv",
      "kit/review-sheet/selection.json",
      d + "/edit",
      false,
    ),
  )
  let edited = d + "/edit/editable.csv"
  assert_true(
    (Some(freeze(src, d + "/edit", d + "/empty", false)) catch { _ => None })
    is None,
  )
  assert_false(@fs.exists(d + "/empty"))
  @fs.write_file(edited, p.input)
  ignore(freeze(src, d + "/edit", d + "/parent", false))
  @fs.write_file(edited, "changed")
  assert_true(
    (Some(apply(src, d + "/parent", src)) catch { _ => None }) is None,
  )
  assert_eq(read(src), raw)
  write_new(d + "/existing", b"kept")
  assert_true(
    (Some(apply(src, d + "/parent", d + "/existing")) catch { _ => None })
    is None,
  )
  assert_eq(read(d + "/existing"), b"kept")
  ignore(apply(src, d + "/parent", d + "/new"))
  assert_eq(read(d + "/new"), p.copy)
  ignore(review(Selection, src, d + "/parent", "", None, d + "/choices"))
  let choices = d + "/choices/decisions.csv"
  @fs.write_file(choices, read("kit/review-selection/decisions.csv"))
  ignore(
    review(
      Selection,
      src,
      d + "/parent",
      "",
      Some(d + "/choices"),
      d + "/chosen",
    ),
  )
  ignore(apply(src, d + "/chosen", d + "/select.csv"))
  assert_eq(parse(read(d + "/select.csv"), "csv")[2][2], "open")
  @fs.write_file(src, raw + b"\n")
  assert_true(
    (Some(apply(src, d + "/parent", d + "/stale")) catch { _ => None }) is None,
  )
  assert_false(@fs.exists(d + "/stale"))
  @fs.write_file(src, raw)
  @fs.write_file(d + "/parent/corrections.json", "{}")
  assert_true(
    (Some(apply(src, d + "/parent", d + "/tampered")) catch { _ => None })
    is None,
  )
  assert_false(@fs.exists(d + "/tampered"))
  assert_eq(read(choices), read("kit/review-selection/decisions.csv"))
}

///|
async test "pseudonym plan and masked copy reproduce retained kit and reject stale or modified plans" {
  let d = @fs.tmpdir(prefix="moonleaf-mask")
  defer @fs.rmdir(d, recursive=true)
  let src = d + "/source.csv"
  let kit = "kit/pseudonymize/"
  let raw = read(kit + "source.csv")
  write_new(src, raw)
  let report = plan(src, "csv", kit + "policy.json", d + "/plan")
  assert_false(report.stringify().contains("ada@example.test"))
  assert_eq(
    read(d + "/plan/corrections.json"),
    read(kit + "private-plan/corrections.json"),
  )
  assert_eq(
    message(read(d + "/plan/plan.json")),
    message(read(kit + "private-plan/plan.json")),
  )
  assert_true(
    (Some(pseudonym_copy(src, d + "/plan", src)) catch { _ => None }) is None,
  )
  assert_eq(read(src), raw)
  ignore(pseudonym_copy(src, d + "/plan", d + "/copy"))
  assert_eq(read(d + "/copy"), read(kit + "client-copy.csv"))
  @fs.write_file(src, raw + b"\n")
  assert_true(
    (Some(pseudonym_copy(src, d + "/plan", d + "/invalid")) catch { _ => None })
    is None,
  )
  @fs.write_file(src, raw)
  @fs.write_file(d + "/plan/corrections.json", "[]")
  assert_true(
    (Some(pseudonym_copy(src, d + "/plan", d + "/invalid")) catch { _ => None })
    is None,
  )
  assert_false(@fs.exists(d + "/invalid"))
}

///|
test "pseudonyms scoped to column with explicit policy and keys" {
  let data = b"id,name,email\n01,A,X\n02,A,Y\n03,a,\n"
  let policy : Json = {
    "key_columns": ["id"],
    "columns": [
      { "column": "name", "mode": "pseudonym", "prefix": "N-" },
      { "column": "email", "mode": "pseudonym", "prefix": "E-" },
    ],
  }
  let (_, _, copy) = pseudonym_plan(data, "csv", policy)
  assert_eq(readback(copy, "csv"), [
    ["id", "name", "email"],
    ["01", "N-0001", "E-0001"],
    ["02", "N-0001", "E-0002"],
    ["03", "N-0002", ""],
  ])
  assert_true(
    (Some(pseudonym_plan(b"id,name,email\n01,,\n", "csv", policy)) catch {
      _ => None
    })
    is None,
  )
  let invalid : Array[Json] = [
    { "column": "id", "mode": "mask", "value": "" },
    { "column": "name", "mode": "mask", "value": "", "unknown": false },
    { "column": "missing", "mode": "mask", "value": "" },
    { "column": "name", "mode": "pseudonym", "prefix": "!" },
  ]
  for rule in invalid {
    assert_true(
      (Some(
        pseudonym_plan(data, "csv", { "key_columns": ["id"], "columns": [rule] }),
      ) catch {
        _ => None
      })
      is None,
    )
  }
}

///|
async test "batch command preserves assigned rows; a v1 notice is accepted without bypassing integrity" {
  let d = @fs.tmpdir(prefix="moonleaf-batch")
  defer @fs.rmdir(d, recursive=true)
  let kit = "docs/samples/review-batches/"
  let src = kit + "source.csv"
  ignore(export_sheet(src, "csv", kit + "selection.json", d + "/work", true))
  let path = d + "/work/manifest.json"
  let manifest = @utf8.decode(read(path)).replace(
    old="Text-value readback only",
    new="Python text-value readback only",
  )
  @fs.write_file(path, manifest.replace(old="Python text-value", new="Unknown"))
  @fs.write_file(d + "/work/editable.csv", read(kit + "reviewed.csv"))
  assert_true(
    (Some(freeze(src, d + "/work", d + "/frozen", true)) catch { _ => None })
    is None,
  )
  @fs.write_file(path, manifest)
  let receipt = freeze(src, d + "/work", d + "/frozen", true)
  assert_eq(text(receipt, "batch_manifest_sha256"), digest(read(path)))
  ignore(apply(src, d + "/frozen", d + "/copy"))
  assert_eq(
    parse(read(d + "/copy"), "csv"),
    parse(read(kit + "expected-copy.csv"), "csv"),
  )
}

///|
async test "a failed quoted-copy readback leaves the new file unverified and preserves retry" {
  let (raw, p) = example()
  let d = @fs.tmpdir(prefix="moonleaf-readback")
  defer @fs.rmdir(d, recursive=true)
  let src = d + "/source"
  write_new(src, raw)
  let bad = b"id,value\n1,unquoted\n"
  assert_true(
    (Some(publish(src, raw, d + "/bad", bad, "csv")) catch { _ => None })
    is None,
  )
  assert_eq(read(d + "/bad"), bad)
  assert_eq(read(src), raw)
  publish(src, raw, d + "/retry", p.copy, "csv")
  assert_eq(read(d + "/retry"), p.copy)
}
