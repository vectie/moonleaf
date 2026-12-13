# Handoff

## Local review commands and test runners

Run `moon run --target native tools -- review_sheet` with the subcommand and
paths in [the review guide](../REVIEW_SHEETS.md). Selection, batch, merge,
rebase and pseudonymization share the same native I/O and copy verification.
A frozen v1 handoff can retain its original diagnostic text. Accept only the
three exact historical notices and continue hashing the supplied manifest.

Run [the command replay](../../tests/journeys/README.md) against generated JS
from the same checkout. A workspace build inserts `vectie/moonleaf` after
`js/debug/build` in its output path. A MoonBit growable Array is not a JavaScript
argument array in the current ABI. The shared Node host passes FixedArray to
the declarative Reflect.apply binding. Keep the original file descriptor for
inspection and bounded reading. Reopen the destination separately for the
post-write check. A failed readback leaves the new file unverified.

## MoonDesk preview contracts (2026-12-12)

`@docx.display_document` projects the original OPC package into
`moonleaf.docx.display.v1`. Keep the source paragraph index on table cells
and normal paragraphs. Repeated text is common, and matching on prose alone
can direct a save to another paragraph. Use `display_field` for optional
properties. The default JSON representation of `Some(0)` is `[0]`, which
breaks heading levels and CSS measurements in JavaScript. Embedded images
come only from package relationships. Unknown image types have a visible
placeholder. The reader exposes cached fields and never evaluates instructions.

`@pdf_view.open` retains a document and `display_page` produces
`moonleaf.pdf.page.v1` for a one-based page. The preview maintains its own
graphics state stack including the selected font. It uses pdflite content
operators independently of the Markdown reader below. Keep CFF glyph paths
in PDF coordinates until canvas painting. Applying another vertical flip to
these outlines inverts equations. Leave `systemFonts` set when outlines are
unavailable so the host can disclose approximate typography.

Identity-H/V TrueType subsets use CIDToGIDMap or the identity mapping to
choose outlines. Glyph selection from the Unicode fallback can lose accents
and ligatures. Keep TrueType hint programs and PDF calculator functions
disabled. Check both inline and external images with and without interpolation.
Chrome enables smoothing by default, which blurred enlarged pixel diagrams.
The offline Chrome test now probes the four pixels at either side of the edge.

Run `moon test --target js docx pdf_view` and the MoonDesk integration tests
after changing either wire format. These scenes support interactive reading.
They provide no print-ready evidence and must never replace editable sources.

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
See `docs/PDF_TEXT_EXTRACTION.md` for the fresh-checkout build commands.

## Local package checks (2026-12-12)

The MoonSuite distribution pairs `vectie-moonleaf-0.1.54.zip` with
`moonbitlang-pdflite-0.3.6-moonsuite-patched.zip`. The second archive adds
explicit MoonBit trait calls on top of the pinned graphics-state repair.
`moon package` checks commands and documentation examples across the whole
workspace, including code outside the viewer build. With Moon 0.1.20261126
the older implicit calls fail in the font-report command, PostScript and
outline error formatting and the subsetter example. The patched archive
retains the upstream module name, version, license and provenance record.

The `pdf_text` regression reads byte 0x80 in two encodings, with and without
positioning. Run it from every outer workspace to check the selected parser.
