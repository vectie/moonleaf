# MoonLeaf command regression checks

Run at the MoonLeaf repository root with the MoonBit toolchain, Node and a
local filesystem supporting hard links and symbolic links. Use absolute paths
and a fresh evidence directory. Node runs the generated command artifacts.

```sh
moon build --target js --target-dir /absolute/build cmd/* tests/journeys/readback_fault
moon run --target native --target-dir /absolute/build tests/journeys -- /absolute/build /absolute/fresh-evidence
moon test --target native --target-dir /absolute/build tools
```

To select one suite, append its filename without the `.jsonl` suffix to the
replay command. Both the workspace and standalone debug layouts are supported.
All 533 invocations cover 219 successes and 314 expected refusals. The four
separate scripts in `tests/*_cli.mbtx` exercise query, stack, reconcile and
consolidate against live files. Run these scripts with `--target native`.

## Independent controls

The 18 case files preserve synthetic inputs and results from passing tests of
the prior command host under Node 24.21.0. Fifteen suites used independent
standard-library readers for delimited data, JSON, worksheet XML, ZIP integrity
and document edits as applicable. Three originally exercised corrections,
JSON records and XLSX table extraction through Node. The workbook checks
included openpyxl 3.1.5. The optional python-docx and python-pptx producer
reopens were unavailable during this capture. Those fixture producers remain
credited in [the source manifest](../../kit/fixture-sources.v1.json).

This is a replay of independently checked outputs. It does not rerun those
external readers. Read each row's label and arguments when a case fails.
The harness verifies the input archive's SHA-256 before decompression, then
checks every fixture's CRC and content digest. Each row creates a new directory,
reproduces input and destination conditions, runs the real generated command
and compares exit status, stderr reason, stdout size and digest, and the state
and digest of every referenced path. An empty stdin digest denotes zero bytes.
`@0`, `@1` and so on refer to the row's path list. Refusal cases include
missing parents, directory inputs, symlinks, hard links and existing files.

Portable digests replace transient absolute paths and encoded URL paths with
indexed placeholders. The outline report must first contain the actual
output file digest. Host stack frames and source locations are excluded from
diagnostic comparisons. The readback failure uses a separate test-only
MoonBit entry point running the same XLSX command with a corrupting reader
after a real exclusive write. No shipping flag enables this behavior.

## Restore and rebuild synthetic Office fixtures

```sh
moon run --target native --target-dir /absolute/build tests/journeys -- --fixtures /absolute/fresh-kit
```

`original/kit` contains the ten byte-identical Office inputs from the verified
bundle. `rebuilt/kit` contains new MoonBit archives with the same ordered
parts, verified byte for byte after reopening. Request and selection digests
are rebound to the new archives. The report identifies the original producer,
both archive hashes and matched part counts. Producer versions describe the
retained inputs only. Repacking does not rerun a producer, author a new
spreadsheet model, recalculate formulas or establish visual acceptance.

Keep the cases, content-addressed bundle and provenance manifest together.
Review expected changes against independent readers before replacing any
reference digest. Never refresh baselines from the implementation under test.

For a Node smoke check of both generated browser globals, run
`moon run --target js tests/browser_contracts.mbtx -- /absolute/build/js/debug/build/vectie/moonleaf/cmd`.
This checks the published functions without opening a browser.
