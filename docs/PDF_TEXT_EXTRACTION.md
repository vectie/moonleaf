# PDF text extraction

`pdf_text.extract_with_details` returns extracted Markdown, structured
`extraction_warnings`, `checksum_verification`, and `truncated_pages`.
The existing `extract` method returns the same text for compatibility.
The `preview extract-pdf SOURCE OUTPUT [MAX_BYTES]` command writes the text file
and prints a `moonleaf.pdf-text-extraction.v1` JSON receipt with this metadata.

The source file budget remains at most 32 MiB, extraction is limited to the first
100 pages, and output text to one million characters. No OCR is performed.

## Damaged source Flate checksums

Some actual issuer reports contain complete DEFLATE bodies whose zlib trailers
are missing bytes or fail checksum verification. Version 0.1.49 adds recovery
specifically for PDF text extraction. The ordinary pdflite decoder stays strict.

Recovery considers non-image streams with a single Flate filter and no predictor.
It requires a valid zlib header, no preset dictionary, a fully completed raw
DEFLATE body, at most four remaining trailer bytes, and bounded output. An
incomplete or malformed raw body still fails extraction. Each recovered stream is
limited to 8 MiB; total recovered stream output is limited to 32 MiB.

The decoder does not manufacture a checksum or claim source verification. The
receipt records `source_zlib_checksum_unverified`, the original object number,
compressed byte count, consumed raw-body bytes and remaining trailer bytes.
`checksum_verification` is `unverified_recovered_streams` when recovery occurs.
The extracted text also includes an explicit source warning. Consumers should
retain this metadata alongside quotations and extracted facts.

If the source parser skipped compressed resource dictionaries because their
object-stream checksum failed, extraction restores only missing original members
from the fully recovered object-stream body. It uses pdflite's existing member
offset parser and PDF object parser, checks each member boundary, and preserves
existing objects. The receipt records `source_object_stream_members_recovered`.
This restores actual source font resources without inventing font mappings.

This repair was applied to the actual Tencent 2026 interim and 2025 annual
reports acquired from HKEXnews. The interim report included a 2,133-byte source
stream whose zlib trailer was incomplete. Recovery used its fully completed raw
body and kept the source checksum unverified. No synthetic PDF or test suite was
used for this change.

## Saved graphics states and font decoding

The local `moon.work` selects the adjacent `../pdflite` source module (published
0.3.6 with the repair documented in `SOURCE_PROVENANCE.md`). Its Markdown
readers restore the text font when `Q` restores a saved `q` graphics state. The
positioned reader also restores font size and leading alongside its existing
transformation matrix. Text matrices are not graphics-state parameters and are
not restored by `Q`.

Keep MoonLeaf and the repaired pdflite repository as sibling directories. Run
`moon build cmd/preview --target native --release` from MoonLeaf to rebuild the
native extractor. If an outer MoonSuite `moon.work` includes MoonLeaf, include
the repaired pdflite module in that same outer workspace too; the nested
MoonLeaf workspace does not override its parent's dependency resolution.

For the local 0.1.54 distribution, verify the supplied checksums, then unpack
the two source archives into fresh sibling directories named `moonleaf` and
`pdflite`. Use the MoonSuite-patched 0.3.6 archive for the current compiler.
It contains the Markdown fix and explicit trait calls needed for packaging.

```sh
unzip -q vectie-moonleaf-0.1.54.zip -d moonleaf
unzip -q moonbitlang-pdflite-0.3.6-moonsuite-patched.zip -d pdflite
moon -C moonleaf test --target js pdf_text
moon -C moonleaf package
```

To reproduce the original graphics-state repair before those compiler
compatibility changes, run these commands from the MoonLeaf repository (the
private dependency requires access to `vectie/pdflite`):

```sh
git clone --branch codex/pdf-text-state git@github.com:vectie/pdflite.git ../pdflite
git -C ../pdflite checkout 9023c32378ac49745a2fad81749461138b284b02
moon build cmd/preview --target native --release
```

If `../pdflite` already exists, fetch the same branch and select that commit
there instead of cloning over it; preserve any local work first. The pinned
commit contains the graphics-state fix after the separate published-source
baseline commit `5b8dfad`.

This fixes valid official 510310 ETF reports whose page content temporarily
selects a Chinese Identity-H font, then restores a WinAnsi font through `Q`.
The previous reader incorrectly retained the Chinese decoder for subsequent
ASCII text and failed with `BadText`. Character decoding remains strict and
source bytes are unchanged.

The actual source documents are the SSE-hosted 510310 2025 annual report
(`2026-03-31/510310_20260331_K996.pdf`), 2026 interim report
(`2026-08-31/510310_20260831_6DXN.pdf`) and 2024 annual report
(`2025-03-31/510310_20250331_2FYG.pdf`). Their complete bounded extraction
receipts are recorded by MoonFish's national-team holder import.
