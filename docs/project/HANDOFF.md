# Handoff

## PDF extraction: q/Q font state (2026-11-29)

Valid 510310 ETF reports exposed a pdflite 0.3.6 Markdown graphics-state bug:
`Q` restored only the CTM, leaving a font selected inside `q` active. Subsequent
WinAnsi text was decoded as Identity-H and raised `BadText`. Both positioned
and sequential readers in the adjacent `../pdflite` source repository now
restore the saved font; positioned text also restores size and leading. Do not
weaken the strict font decoder or bypass complete source documents to hide this
failure.

`moon.work` includes `../pdflite`; retain that source dependency when building
native `cmd/preview`. Its published source provenance, original 0.3.6 module
version and license are recorded in `../pdflite/SOURCE_PROVENANCE.md`. The
declared upstream Git repository was not accessible when this repair was made.

When MoonLeaf is built as a member of an outer workspace, that outer
`moon.work` must also list the same `../pdflite` module. The outer workspace
selects dependencies; MoonLeaf's nested workspace alone does not establish the
override in that build. Do not silently fall back to the unpatched registry
release. For a standalone rebuild, run
`moon build cmd/preview --target native --release` from MoonLeaf. The workspace
artifact is `_build/native/release/build/vectie/moonleaf/cmd/preview/preview.exe`.

The repaired source is published privately at `git@github.com:vectie/pdflite.git`
on branch `codex/pdf-text-state`, pinned to
`9023c32378ac49745a2fad81749461138b284b02`. Clone it as MoonLeaf's sibling
`../pdflite`, or fetch and select that commit in an existing clean checkout.
See `docs/PDF_TEXT_EXTRACTION.md` for the exact fresh-checkout build commands.
