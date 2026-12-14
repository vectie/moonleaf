# MoonLeaf architecture

MoonLeaf (`vectie/moonleaf`) is a pure MoonBit core for bounded document preview, conservative Office Open XML (OOXML) editing, and typed tabular intake. The same source compiles to native, JavaScript, Wasm, and Wasm-GC targets. Host applications such as MoonDesk own file pickers, permissions, UI rendering, and save destinations. MoonLeaf owns archive safety, format parsing, neutral projections, and save-as-copy verification.

Read [Responsibility and testability](RESPONSIBILITY_AND_TESTABILITY.md) for package ownership rules and test seams, and [Product contract](PRODUCT_CONTRACT.md) for the capability matrix and host obligations.

## Layer overview

```text
Host / CLI (MoonDesk, cmd/*, tools)
        |
        v
Root facade (vectie/moonleaf: open, DocumentSession, VerifiedDocumentCopy)
        |
        +--> OOXML formats (docx, xlsx, pptx) --> opc (ZIP/OPC policy, CRC) --> xml (DOM/parser)
        |
        +--> Legacy & PDF formats (xls, pdf_text, pdf_view)
        |
        +--> Tabular pipeline (csv, jsontable, table_exports)
        |
        v
Neutral outputs (scene, docx.display_document, pdf_view, render evidence)
```

Dependencies point downward so lower packages stay free of format semantics and UI toolkits.

## Package map

| Package | Responsibility | Boundary and notes |
| --- | --- | --- |
| root (`vectie/moonleaf`) | Filename dispatch (`open`, `open_with_policy`) and stateful edit sessions (`DocumentSession`, `VerifiedDocumentCopy`) | Coordinates formats and verification without owning format parsing rules |
| `xml` | Namespace-tolerant XML tokenizer, DOM, parser, and serializer | No ZIP, OPC path, or archive-policy knowledge |
| `opc` | ZIP/OPC access via `hustcer/fzip`, `ArchivePolicy` budgets, path containment, CRC checks, relationships | Preserves unknown and unedited part payloads byte-for-byte, see [Archive security](ARCHIVE_SECURITY.md) |
| `scene` | Host-neutral `Document` variants (`TextDocument`, `WorkbookDocument`, `PresentationDocument`), plain text, sheet filter/sort | No UI widgets or desktop drawing code |
| `docx` | WordprocessingML reader, styles and numbering, `preview_document`, `display_document` (`moonleaf.docx.display.v1`), layout audit, bounded `w:t` edits | Unsupported layout fails closed or stays explicit |
| `xlsx` | SpreadsheetML reader, inspection, inline-text cell updates, formula-preserving batch text replacement, named tables, bounded column shifts | No formula recalculation engine |
| `pptx` | PresentationML slide, shape, table, picture, and speaker-note reader, exact `a:t` text replacement | No animation or full slide layout engine |
| `xls` | Legacy binary Excel workbook reader projecting into `@scene` workbooks | Read-only workbook projection |
| `pdf_text` | Page-oriented Markdown text extraction via `moonbitlang/pdflite` | No OCR or print layout fidelity |
| `pdf_view` | Per-page display lists (`moonleaf.pdf.page.v1`) with graphics state stack, CFF/TrueType outlines, raster XObjects, inline images, sampled gradients | Interactive reading view only, never print-ready evidence |
| `render` | Typed `moonleaf.render-evidence.v1` contract, bounded layout profile checks, static TrueType embedding, native DOCX-to-PDF bytes | Fail-closed when a document exceeds the supported profile |
| `image_preview` | Bounded image-preview policy checks for hosts and JS adapters | Policy checks only, no full media decoder |
| `csv` | Bounded UTF-8 CSV/TSV parser, serializer, whole-table replacement, verified column insert/delete copies | Explicit UTF-8 and delimiter handling |
| `jsontable` | Shared typed `Table` pipeline for JSON/JSONL, nested JSON records and line items, XML records, fixed-width ASCII, Markdown tables, typed delimited import, and DOCX/XLSX/PPTX tables | Supports query, summary, pivot, unpivot, lookup, stack, consolidate, reconcile, and keyed cell corrections |
| `table_exports` | Shared CSV, JSON, and XLSX export helpers for `Table` values | Writes fresh copies without rewriting sources |
| `cmd/*` | Standalone native and JS CLIs (`cmd/preview`, `cmd/host`, `cmd/browser_exports`, `cmd/docx-edit`, `cmd/xlsx-edit`, `cmd/pptx-edit`, `cmd/pptx-outline`, `cmd/xlsx-compare`, and tabular CLIs) | Thin command wrappers over library packages |
| `tools` | Native CSV/TSV review workflow runner (`review_sheet`, selection, batch, merge, rebase, pseudonymization) | Shared bounded file I/O and post-write readback checks |
| `kit/`, `tests/` | Independent fixture kits, command journey replays, and regression suites | Verification assets, not runtime dependencies |

## Data and control flow

### Read and preview path

1. Callers pass a filename and raw bytes to `open` or `open_with_policy`, or invoke a format package directly for rich views such as `@docx.display_document` or `@pdf_view.open`.
2. CSV, TSV, JSON, JSONL, and legacy `.xls` inputs decode straight into `@scene.WorkbookDocument`.
3. OOXML inputs (`.docx`, `.xlsx`, `.pptx`) enter `@opc.open_with_policy`, where MoonLeaf inspects central-directory metadata against `ArchivePolicy`, rejects unsafe paths and aliases, extracts with mandatory CRC verification, and verifies extracted names and sizes.
4. Format readers parse the required XML parts through `xml` and return `@scene.Document` along with structured warnings.

### Edit and save-as-copy path

1. Hosts open an OOXML file with `open_session` or `open_session_with_policy`, capturing the active `ArchivePolicy`, format capabilities (`DocumentCapabilities`), diagnostics (`DocumentDiagnostic`), and baseline scene.
2. Conservative edits target explicit coordinates or text occurrences (`replace_text`, `set_cell_text`, or source-bound correction recipes) and reject unsupported targets such as formula cells or non-anchor merged cells. Every edit returns a new in-memory package and leaves original bytes untouched.
3. Calling `save_as_copy` serializes the updated package, reopens the generated bytes under the session's `ArchivePolicy`, re-renders the neutral scene, and checks exact part-name and unedited-payload equality (see [Preservation matrix](PRESERVATION_MATRIX.md)).
4. MoonLeaf returns a `VerifiedDocumentCopy` with the new bytes and a clean `DocumentSession` only after reopen and comparison pass.

## Boundaries and host contracts

UI components, file dialogs, OS sandboxing, and destination overwrite confirmation stay outside MoonLeaf. Hosts integrate through MoonBit packages or cross-target JSON wire formats (`moonleaf.docx.display.v1`, `moonleaf.pdf.page.v1`, and `moonleaf.render-evidence.v1`).

Archive limits, path checks, and print profiles fail closed on bad or unsupported inputs. Hosts must never silently retry with a looser `ArchivePolicy`, and they must never run another Office engine and label the output with a MoonLeaf render-evidence receipt.

PDF parsing builds against the sibling `../pdflite` workspace override recorded in [Handoff](project/HANDOFF.md) and [PDF text extraction](PDF_TEXT_EXTRACTION.md). Any outer workspace that includes MoonLeaf needs the same `../pdflite` entry so builds do not fall back to the unpatched registry release.
