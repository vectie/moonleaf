///|
async fn main {
  let output = match @env.args() {
    [_, "review_selection", "export", source, parent, dest] =>
      review(Selection, source, parent, "", None, dest)
    [_, "review_selection", "select", source, parent, dir, dest] =>
      review(Selection, source, parent, "", Some(dir), dest)
    [_, "review_merge", "export", source, left, right, dest] =>
      review(Merge, source, left, right, None, dest)
    [_, "review_merge", "prepare", source, left, right, dir, dest] =>
      review(Merge, source, left, right, Some(dir), dest)
    [_, "review_rebase", "export", source, parent, current, dest] =>
      review(Rebase, source, parent, current, None, dest)
    [_, "review_rebase", "prepare", source, parent, current, dir, dest] =>
      review(Rebase, source, parent, current, Some(dir), dest)
    [_, "pseudonymize", "plan", fmt, source, policy, dir] =>
      plan(source, fmt, policy, dir)
    [_, "pseudonymize", "apply", source, dir, dest] =>
      pseudonym_copy(source, dir, dest)
    [_, "review_sheet", "export", fmt, source, scope, dest] =>
      export_sheet(source, fmt, scope, dest, false)
    [_, "review_sheet", "batch-export", fmt, source, scope, dest] =>
      export_sheet(source, fmt, scope, dest, true)
    [_, "review_sheet", "propose", source, dir, dest] =>
      freeze(source, dir, dest, false)
    [_, "review_sheet", "batch-propose", source, dir, dest] =>
      freeze(source, dir, dest, true)
    [_, "review_sheet", "apply", source, dir, dest] => apply(source, dir, dest)
    _ =>
      fail(
        "usage: tools review_sheet | review_selection | review_merge | review_rebase | pseudonymize",
      )
  }
  println(output.stringify(escape_slash=false))
}
