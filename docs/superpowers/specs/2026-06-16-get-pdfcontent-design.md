# Get-PDFContent — Pure-PowerShell PDF Text Extraction Engine

**Date:** 2026-06-16
**Status:** Approved (Approach B — layered private engine, executed in incremental "tracer-bullet" order). Hardened 2026-06-16 after a 4-dimension adversarial spec review.
**Goal:** A self-contained, dependency-free PowerShell engine that extracts text from PDF files by
parsing the raw PDF binary, replacing the Word-COM extraction currently used by `Convert-PDFtoMD`.

## Problem

`Public/Convert-PDFtoMD.ps1` extracts PDF text by driving a hidden **Word.Application COM object**
(`$word.Documents.Open(...)`, `$doc.Content.Text`). This is exactly the dependency we want to
eliminate: it requires Microsoft Word installed, spawns/leaks `WINWORD` processes (mitigated today
with a `finally` block of `ReleaseComObject` + triple `GC::Collect`), and is unavailable in headless
/ CI / locked-down environments.

We want a **pure-PowerShell** replacement with **no external dependencies**: no Adobe CLI, no Word/
Office COM, no Ghostscript, no Python, and no third-party managed libraries (iTextSharp, PdfPig,
PDFsharp). The only permitted machinery is the .NET Base Class Library that already ships inside
PowerShell.

### Prior art in this workspace

The user has already prototyped FlateDecode inflation. `get-pdfcontent\_decoded_streams.txt` shows
correctly inflated content streams labelled `STREAM n (skip=2, declen=...)` — the zlib 2-byte-header
skip is already understood — and `STREAM 0` contains clean operators
(`BT /F1 60 Tf ... [(PDF and OpenT)52(ype )] TJ ET`). The failures observed are the predictable
ones: (1) image/binary XObject streams decoded as if they were text (`EEEE…BBBB` garbage in
`STREAM 1`, and a 678 KB `_prose.txt`), (2) no real operator tokenizing, and (3) no font/encoding
resolution. This design fixes exactly those three problems.

## Research findings (drives the design)

A deep, multi-source, adversarially-verified research pass (2026-06-16) established:

- **`System.IO.Compression` is genuinely "baked in."** `DeflateStream` ships in every relevant
  runtime; **`ZLibStream` (RFC 1950) ships in .NET 6+ / PowerShell 7.2+** and handles the zlib
  wrapper automatically. This module targets PS 7.6+, so `ZLibStream` is available and the manual
  2-byte-header skip is **not required** (we keep a `DeflateStream`+skip-2 fallback purely
  defensively). [MS Learn: DeflateStream](https://learn.microsoft.com/en-us/dotnet/api/system.io.compression.deflatestream)
- **PDF `FlateDecode` content streams can be inflated with the BCL alone** — no PDF library. The
  dependency-free reference technique (DeflateStream + operator extraction) is documented at
  [blog.dotnetframework.org](https://blog.dotnetframework.org/2021/05/31/high-performance-extraction-of-unstructured-text-from-a-pdf-in-c/);
  a native-PowerShell DEFLATE primitive exists at the
  [vortexau gist](https://gist.github.com/vortexau/13de5b6f9e46cf419f1540753c573206).
- **The naive `\((?<Content>.*?)\)Tj` regex was REFUTED (3 independent verifiers).** It breaks on
  escaped/nested parens, hex strings, and `TJ` arrays. A real **tokenizer** is mandatory.
- **`TJ` array numbers are kerning/position adjustments, not text** — discard them (use only as a
  word-break heuristic). [shreevatsa PDF structure](https://shreevatsa.github.io/site/pdf-structure.html)
- **PDF 1.5+ object streams (ObjStm) and xref streams add a real decode layer.** Objects inside an
  ObjStm are addressed by xref Type-2 entries (`2 objstm-number index`) and the ObjStm content is
  itself FlateDecode-compressed. [qpdf object streams](https://qpdf.readthedocs.io/en/stable/object-streams.html)
- **The bytes in a `Tj` string are font-specific character codes, not Unicode.** Correct recovery
  needs the font `/Encoding` (+ `/Differences`) and, for non-trivial fonts, the `/ToUnicode` CMap.
  Glyph→Unicode is lossy for some ligatures (a hard ceiling even when parsing succeeds).
  [llamaindex: why reading PDFs is hard](https://www.llamaindex.ai/blog/why-reading-pdfs-is-hard)
- **Encrypted PDFs require decrypt-before-inflate** (RC4/AES via `/Encrypt`); **scanned/image-only
  PDFs contain no character data** and require OCR. Both are out of scope for the dependency-free
  core (see Non-goals + the `-OcrFallback` seam).
- **No complete pure-PowerShell parser handling ObjStm + CID/ToUnicode end-to-end surfaced in the
  wild.** This is a from-scratch build; the research did not find a drop-in to copy.

## Constraints (non-negotiable)

- **PowerShell 7.6+ / .NET 9 BCL only.** Matches `PowerGenAI.psd1` (`PowerShellVersion = '7.6'`,
  `CompatiblePSEditions = @('Core')`). `ZLibStream` is therefore available.
- **No external dependencies whatsoever** — only types already present in the PS 7.6 runtime
  (`System.IO`, `System.IO.Compression`, `System.Text`). No `Add-Type` of third-party assemblies,
  no NuGet, no COM.
- **Module conventions:**
  - Private engine functions: `function Verb-PDFNoun { ... }` — **module-scoped** (no `global:`),
    dot-sourced from `Private/`, tested via `InModuleScope PowerGenAI`. Comment-based help with
    `.NOTES` noting "Private (not exported)."
  - Public function: `function global:Get-PDFContent { ... }` in `Public/`, registers its own slash
    command on load.
  - Utility code that is not gateway-specific drops the `GenAI` infix (consistent with the existing
    `Convert-PDFtoMD` and `Get-FileContent`). The PDF engine uses a `-PDF` naming family.
- **Must pass existing CI** (`.forgejo/workflows/ci.yml` — Pester + PSScriptAnalyzer) and
  `PSScriptAnalyzerSettings.psd1`.
- **The engine never throws on a malformed PDF** — it degrades and records diagnostics.

## Goals

1. `Get-PDFContent` public function that returns extracted text from a PDF (string by default,
   structured object with `-Detailed`).
2. Reliable extraction for the common case: unencrypted, classic-xref **and** PDF 1.5+
   ObjStm/xref-stream layouts, FlateDecode content streams, simple (WinAnsi/Standard/Differences)
   **and** Type0/CID fonts that carry a `/ToUnicode` CMap.
3. Honest degradation: detect and clearly report encrypted, image-only, and low-confidence cases
   instead of emitting garbage; never dump binary/image bytes as "text."
4. Rewire `Convert-PDFtoMD` to use this engine, removing all Word COM.
5. A documented `-OcrFallback` seam so OCR can be plugged in later without touching the core.

## Non-goals (v1) / future stages

- **Encryption decryption** (RC4 + MD5 legacy, AES + SHA-256 modern). v1 **detects** `/Encrypt` and
  reports; it does not decrypt. This is a large, well-bounded future stage.
- **OCR of scanned/image-only PDFs.** Out of scope for the core (would cross the no-dependency line);
  exposed only via the user-supplied `-OcrFallback` scriptblock.
- **Faithful layout/reading-order reconstruction** (columns, tables, RTL). v1 uses simple
  position-based line/space heuristics; high-fidelity layout is explicitly not promised.
- **Rare stream filters** beyond FlateDecode (LZWDecode, ASCII85Decode, ASCIIHexDecode,
  RunLengthDecode). v1 implements FlateDecode + raw pass-through; others are a future stage and are
  reported in `Diagnostics.FiltersSeen` when encountered so their absence is never silent.
- **Glyph reconstruction for CID fonts without `/ToUnicode`** (Identity encodings where codes are
  GIDs). Marked low-confidence; not reconstructed.

## Design

### 1. Module layout

```
Private/                              (module-scoped engine, dot-sourced first)
  ConvertFrom-PDFDocument.ps1         orchestrator: bytes -> result object
  Read-PDFCrossReference.ps1          xref table | xref stream | brute-force fallback + trailer
  Get-PDFObject.ps1                   recursive-descent object parser + ObjStm resolution + cache
  Expand-PDFStream.ps1                stream filters (FlateDecode via ZLibStream) + pass-through
  Read-PDFTokens.ps1                  content-stream tokenizer (the regex replacement)
  ConvertFrom-PDFContent.ps1          token walk -> text-state machine -> Unicode text
  Resolve-PDFFont.ps1                 /Encoding + /Differences + /ToUnicode -> code->Unicode + confidence

Public/
  Get-PDFContent.ps1                  thin wrapper + /readpdf slash command
  Convert-PDFtoMD.ps1                 REWIRED: Word COM removed, calls the engine

tests/
  Private.<Stage>.Tests.ps1          one per engine function
  Public.GetPDFContent.Tests.ps1
  Public.PDFtoMD.Tests.ps1           proves Word-COM-free
  fixtures/Build-Fixtures.ps1        reproducible synthetic-PDF generator
  fixtures/*.pdf                      generated corpus (committed)
```

`Get-PDFContent` and `Convert-PDFtoMD` both call `ConvertFrom-PDFDocument`; the engine is the single
source of extraction truth.

### 2. Pipeline (data flow): bytes -> text

**Stage 1 — Load.** `[System.IO.File]::ReadAllBytes($path)` → a raw `byte[]`. All offset arithmetic
is byte-accurate (PDFs interleave binary and ASCII; never decode the whole file as UTF-8). Verify the
`%PDF-` magic; capture the version (`%PDF-1.x` / `%PDF-2.0`). A companion Latin1 string view
(`[System.Text.Encoding]::Latin1`) is used for keyword/regex scanning where byte↔char is 1:1.

**Stage 2 — Cross-reference + trailer** (`Read-PDFCrossReference`):
- Scan backwards from EOF for the last `startxref` → integer offset → parse the xref at that offset.
- **Classic table** (`xref` keyword): parse each subsection header (`start count`) then fixed
  20-byte entries (`nnnnnnnnnn ggggg n|f`). Read the following `trailer` dict
  (`/Root`, `/Size`, `/Prev`, `/Encrypt`, `/ID`).
- **Xref stream** (`/Type /XRef` object): inflate it, read `/W [w1 w2 w3]` field widths and optional
  `/Index`, decode binary entries — **Type 0** (free), **Type 1** (`offset, gen`), **Type 2**
  (`objstm-number, index-within-stream`). `/Root`/`/Encrypt`/etc. live in the stream dict.
- Follow `/Prev` (and `/XRefStm`) chains for incremental updates; **first/newest definition wins**;
  guard with a visited-offset set against cycles.
- **Fallback (robustness):** if xref parsing fails or yields nothing, brute-force scan the Latin1
  view for `(\d+)\s+(\d+)\s+obj` to build an object→offset map, and locate `trailer`/`/Root`. This
  is what lets the engine survive the malformed PDFs that defeat strict parsers.
  - **Duplicate-object tie-break:** incremental updates can define the same object number more than
    once. When the scan finds duplicates, keep the definition with the **highest generation number**
    (the second integer); on a tie, keep the one at the **highest byte offset** (latest in file
    order). This mirrors the `/Prev`-chain "newest wins" rule.
- Output: an **object location table** (`objNum -> {Kind=Offset|InObjStm; Offset|StreamObj,Index}`)
  plus the trailer dict.

**Stage 3 — Object resolution** (`Get-PDFObject`):
- A recursive-descent parser for the PDF object grammar: dictionaries `<< >>`, arrays `[ ]`, names
  `/Name` (with `#xx` hex escapes), literal strings `( )` (balanced parens, `\n \r \t \b \f \( \) \\`
  and `\ddd` octal escapes, line-continuation), hex strings `< >`, numbers (int/real), `true`/
  `false`/`null`, indirect references `N G R`, and stream objects (dict + `stream`…`endstream` with
  raw bytes sliced by `/Length`, resolving `/Length` if it is itself a reference).
  - **`/Length` bootstrap (circular-dependency guard):** a stream's `/Length` may be an indirect
    reference, but the location table needed to resolve it is built *during* Stage 2 — and the very
    first stream parsed can be an **xref stream** whose `/Length` is itself a reference. Rule: if
    `/Length` is a direct integer, use it; if it is an unresolved reference (or missing), **scan
    forward from `stream` to the next `endstream`** to delimit the bytes. Non-bootstrap stream
    objects resolve `/Length` references normally once the table is complete.
- Given a reference, consult the location table. If **Offset**, parse the object at that byte offset.
  If **InObjStm**, load object-stream `S` (a normal stream object), inflate it, and read its header
  of `N` integer pairs `(objNum, offset)`. **Offset semantics (ISO 32000 §7.5.7):** each `offset` is
  measured *relative to the first object*, so the object's absolute position in the decompressed
  stream is `/First + offset` (the header pairs occupy bytes `0`..`/First`). Slice sub-object `Index`
  from its absolute start to the next object's absolute start (or end of stream for the last one),
  then parse it with the same grammar. **Cache** inflated ObjStm contents and resolved objects;
  guard reference resolution against cycles.

**Stage 4 — Document model.**
- `trailer/Root` → catalog → `/Pages` → page tree. Walk `Kids` depth-first to leaf `/Page` nodes in
  document order, **inheriting** `/Resources`, `/MediaBox`, `/Rotate` from ancestor `/Pages` nodes.
  Guard against cyclic/deep trees with a visited set + depth cap.
- Per page collect: `/Contents` (a single stream **or** an array of streams → concatenated **with a
  separating whitespace byte**, since operators must not be glued across stream boundaries) and the
  `/Resources/Font` subdictionary (`/F1 -> font object`, possibly an indirect ref).
- If the catalog/page tree is unreachable, fall back to treating every content-bearing stream in the
  file as page content (degraded mode; flagged in diagnostics).

**Stage 5 — Per-page decode** (`Expand-PDFStream` → `Read-PDFTokens` → `ConvertFrom-PDFContent`):
- `Expand-PDFStream` applies the stream's `/Filter`. **FlateDecode** → `ZLibStream` (Decompress)
  over a `MemoryStream`; on failure, retry as raw `DeflateStream` after skipping a leading zlib header
  (`0x78` + `0x01|0x9C|0xDA`).
  - **Filter chains:** `/Filter` may be a single name or an **array**; `/DecodeParms` is then either a
    single dict (applies to all) or an **array of dicts** (one per filter, possibly with `null`
    entries). Apply filters left-to-right in `/Filter` order.
  - **Predictors** (`/DecodeParms /Predictor`, common in xref/ObjStm streams) are applied
    *post-inflate*. `/Predictor` values: `1` = none, `2` = TIFF horizontal differencing, `10`–`15` =
    PNG. For PNG predictors each decompressed scanline is prefixed with a **1-byte filter-type tag**
    (`0`=None,`1`=Sub,`2`=Up,`3`=Average,`4`=Paeth) and is reconstructed row-by-row using
    `/Columns` (and `/Colors`/`/BitsPerComponent`); TIFF predictor 2 has no per-row tag. Implement
    PNG first (most common); add TIFF only if a fixture needs it.
  - Unknown/other filters (LZWDecode, ASCII85Decode, etc.) → return raw bytes + record the filter
    name in `FiltersSeen` (never silently mis-decode).
- `Read-PDFTokens` lexes the inflated content stream into a token list: literal strings (with full
  escape handling + balanced parens), hex strings, array delimiters `[` `]`, names, numbers, and bare
  operator keywords. **This is the verified replacement for the refuted regex approach.**
  - **Inline images (`BI` … `ID` … `EI`):** content streams may embed raw image bytes between the
    `ID` and `EI` operators. The tokenizer **must** recognize `BI`, consume the inline-image
    dictionary up to `ID`, then skip *all* bytes (without tokenizing) until a delimiter-bounded `EI`,
    and resume. Without this, inline-image binary corrupts tokenizing and drops every operator after
    it. Inline images contribute no extractable text and are discarded.
- `ConvertFrom-PDFContent` runs a text-state machine over the tokens:
  - `BT`/`ET` bracket text objects; `Tf` selects the current font (resolved + cached per page).
  - **Show operators** `Tj` (string), `'` and `"` (next-line show), and `TJ` (array): decode each
    string's bytes through the **current font's code→Unicode map** (Stage 6). In a `TJ` array,
    numeric elements are **kerning adjustments — discarded**, except an adjustment more negative than
    `$PDFKerningSpaceThreshold` inserts a space (word-break heuristic).
  - **Positioning** `Td`/`TD`/`Tm`/`T*` (+ `TL` leading): a text-line Y decrease beyond
    `$PDFLineYDeltaThreshold`, or `T*`, emits `\n`; an X gap beyond `$PDFWordXGapThreshold` emits a
    space.
  - **Frozen heuristic constants:** the three thresholds above are module-scoped constants (in
    text-space units, defined in `ConvertFrom-PDFContent`), **not** ad-hoc literals. They are frozen
    so golden-text assertions stay deterministic; changing any one **requires regenerating and
    committing the affected goldens in the same change.** This isolates the only non-exact part of
    extraction behind named, reviewable values.
  - Output: ordered text for the page.

**Stage 6 — Font / encoding resolution** (`Resolve-PDFFont`): for each font resource, build a
`code -> Unicode` map and a `confidence` score:
- **Simple fonts** (`/Type /Font`, `/Subtype /Type1|/TrueType|/Type3`): start from the base encoding
  (`/WinAnsiEncoding`, `/MacRomanEncoding`, `/StandardEncoding`, or the implicit Standard/built-in),
  giving `code(0–255) -> glyphName -> Unicode` via a bundled glyph-name→Unicode table (Adobe Glyph
  List subset, embedded as a PowerShell hashtable — data, not a dependency). Apply `/Encoding
  /Differences` overrides. If `/ToUnicode` is present, **it takes precedence**.
- **Composite fonts** (`/Subtype /Type0`): determine the codespace from the CMap
  (`/Encoding /Identity-H` ⇒ 2-byte codes). Map via `/ToUnicode` (`beginbfchar`/`endbfchar` and
  `beginbfrange`/`endbfrange`, including the `[dst...]` array form). Without `/ToUnicode` under an
  Identity encoding, codes are GIDs with no recoverable text → **do not emit garbage**; mark the run
  low-confidence (placeholder/skip).
- **Confidence** per font ≈ fraction of encountered codes that resolved to a Unicode value; presence
  of `/ToUnicode` or a standard 8-bit encoding ⇒ high. Aggregated to a document score.

**Stage 7 — Assemble result.** Per-page text + a joined document string (pages separated by a single
**form-feed character** `[char]0x0C`, so callers can split on pages unambiguously); metadata from
`trailer/Root/.../Info` (`/Title`, `/Author`, `/Subject`, `/CreationDate`); and the diagnostics
object (Section 4).

### 3. Public API & output contract

```powershell
function global:Get-PDFContent {
  [CmdletBinding()]
  param(
    [Parameter(Mandatory, ValueFromPipeline, ValueFromPipelineByPropertyName)]
    [Alias('FullName','Path')]
    [string[]]$LiteralPath,

    [switch]$Detailed,

    [scriptblock]$OcrFallback
  )
  process { <# resolve each path -> bytes -> ConvertFrom-PDFDocument -> shape output #> }
}
```

- **Default output:** the joined text **string**, **one object emitted to the pipeline per input
  file** (so piping three PDFs yields three strings; with `-Detailed`, three objects).
- **`-Detailed` output object:**
  ```
  Path, FileName, PdfVersion, PageCount,
  Text,
  Pages       : [ { Number, Text } ],
  Metadata    : { Title, Author, Subject, Created },
  Diagnostics : {
    IsEncrypted, ImageOnly, ImageOnlyPages[],
    Confidence (0..1), LowConfidence,
    FontsWithoutToUnicode[], FiltersSeen[],
    DegradedXref (bool), Warnings[], UsedOcrFallback
  }
  ```
- **`-OcrFallback <scriptblock>`:** if supplied **and** the document is image-only **or** yields no
  extractable text, invoke `& $OcrFallback $resolvedPath`; the returned string populates `Text` and
  sets `UsedOcrFallback = $true`. **"No extractable text" is defined precisely** as: the assembled
  text contains no non-whitespace character once page-separator form-feeds are removed (i.e.
  `[string]::IsNullOrWhiteSpace()` after stripping `0x0C`). A page of legitimately-spaced text is
  *not* a trigger. The core remains dependency-free; OCR is the caller's plug-in.
- **Warnings** via `Write-Warning` for: encrypted (detected, not decrypted), image-only (no text
  layer), low-confidence font mapping (naming the offending fonts).
- **Slash command:** `Register-GenAISlashCommand -Name 'readpdf' -Type 'Action'` →
  `Get-PDFContent -LiteralPath $CommandInput` and print the text.

### 4. Edge detection & error handling

- **Encrypted:** `/Encrypt` present in trailer ⇒ `IsEncrypted=$true`. **Checked immediately after the
  trailer is read, before any Stage 5 inflation** (the cross-reference structure itself is not
  encrypted, so detection always works). It is **all-or-nothing**: one `/Encrypt` directive disables
  content extraction for the whole document — v1 skips Stages 5–6, emits a warning, and returns empty
  `Text`. `IsEncrypted` is a **distinct** diagnostic from `ImageOnly` (an encrypted PDF is not marked
  image-only). **Never dumps encrypted bytes.**
- **Image-only:** a page that issues image-XObject draws (`Do` on an `/XObject /Subtype /Image`) with
  **no text-show operators and no `/Font` resources** ⇒ that page is `ImageOnly`; all pages image-only
  ⇒ document `IsImageOnly`. Warn; fire `-OcrFallback` if provided.
- **Low-confidence:** aggregate font confidence below ≈0.6 ⇒ `LowConfidence=$true` + a warning naming
  fonts missing `/ToUnicode`.
- **Degradation philosophy:** the engine **never throws on a malformed PDF.** Every stage is wrapped
  so a per-page or per-object failure is caught, recorded in `Diagnostics.Warnings`, and the
  remaining content still extracts. Only genuinely unusable input (file missing, not a PDF / no
  `%PDF-` magic) throws a terminating error — and only from the public `Get-PDFContent`, not the
  engine.
- **Empty / trivial inputs:** a 0-byte file or one lacking `%PDF-` magic is "not a PDF" → terminating
  error from `Get-PDFContent`. A structurally-valid PDF with **0 pages** (or whose pages yield no
  text) is **not** an error — it returns empty `Text` with `PageCount=0` and a warning, and is an
  `-OcrFallback` trigger.
- **Resource hygiene:** every `MemoryStream` / `ZLibStream` / `DeflateStream` / `StreamReader`
  disposed in `finally`.
- **Cycle/DoS guards:** visited-sets + caps on `/Prev` chains, page-tree depth, and reference
  resolution recursion.
- **Encoding:** tokens read as bytes/Latin1; output assembled as a real Unicode .NET string; output
  files written UTF-8 (matches `Get-FileContent` / `Convert-PDFtoMD`).

### 5. `Convert-PDFtoMD` rewire

- Remove the entire Word COM block: `New-Object -ComObject Word.Application`, `Documents.Open`,
  `Content.Text`, `doc.Close`, `ReleaseComObject`, and the `GC::Collect` cleanup.
- For each `*.pdf` in `$FolderPath`, call the engine (via `Get-PDFContent` or directly
  `ConvertFrom-PDFDocument`), wrap with the existing `--- START/END OF <name> ---` markers, and feed
  the concatenated text to the unchanged gateway flow (`Invoke-GenAIRestCall` →
  `chat/completions` → write Markdown).
- Keep the `/analyze-pdfs` slash command. Update `.SYNOPSIS`/`.NOTES` to drop "Requires Microsoft
  Word installed."

## Testing strategy

- **Pester**, following module conventions: `Import-PowerGenAIForTest` + `InModuleScope PowerGenAI`;
  one `tests/Private.<Stage>.Tests.ps1` per engine function, plus `Public.GetPDFContent.Tests.ps1`
  and `Public.PDFtoMD.Tests.ps1`. Must pass CI + PSScriptAnalyzer.
- **Synthetic corpus** generated by `tests/fixtures/Build-Fixtures.ps1` (reproducible, **no external
  tools** — we author every byte ourselves). The generator is committed so fixtures can be
  regenerated and reviewed; the generated `*.pdf` are also committed for deterministic CI.
  - **Keeping the hard fixtures pure-PowerShell:** the structurally-tricky cases —
    `objstm-xrefstream.pdf` (Type-2 entries, ObjStm offset arithmetic) and `tounicode-cid.pdf`
    (`/ToUnicode` CMap) — are made tractable by exploiting that **`/Filter` is optional on those
    streams.** The generator emits the xref stream, the ObjStm body, and the CMap **uncompressed**,
    so building them is just deterministic byte/offset assembly (the structural parsers are still
    fully exercised; the *compressed* path is covered separately by `flate-text.pdf` and a
    `Expand-PDFStream` round-trip unit test). This avoids any external dependency in the test
    workflow, consistent with the project ethos.
  - **Golden text is hand-authored from the known input**, not captured from engine output — the
    generator knows exactly what text it wrote into each fixture, so the golden is the *intended*
    string. (Capturing engine output as the golden would make the test self-confirming.)

| Fixture | Exercises |
|---|---|
| `simple-text.pdf` | classic xref, uncompressed content stream, WinAnsi — golden exact text |
| `flate-text.pdf` | FlateDecode content stream (ZLibStream path) |
| `objstm-xrefstream.pdf` | PDF 1.5 ObjStm + xref stream (Type-2 resolution); streams **uncompressed** |
| `tj-kerning.pdf` | TJ arrays w/ kerning numbers, escaped/nested parens, hex strings, inline image |
| `differences-encoding.pdf` | `/Encoding /Differences` override |
| `tounicode-cid.pdf` | Type0/Identity-H **with** `/ToUnicode` (CID→Unicode); CMap **uncompressed** |
| `image-only.pdf` | image XObject, no text (image-only detection + OcrFallback) |
| `encrypted-marker.pdf` | trailer `/Encrypt` (detect-only behavior; needn't be decryptable) |
| `multipage.pdf` | page ordering + per-page output |

- **Unit assertions (golden text where possible):** xref table/stream/brute-force fallback (incl.
  duplicate-object tie-break); ObjStm object resolution (a dedicated test builds a minimal ObjStm
  with 2–3 sub-objects and asserts each is sliced via `/First + offset` to the next offset);
  FlateDecode round-trip to known bytes **and a PNG-predictor (`/Predictor 12`) round-trip**;
  tokenizer edge cases (escaped/nested parens, hex, arrays, **`BI…ID…EI` inline-image skip**); `TJ`
  kerning discarded; WinAnsi / Differences / ToUnicode / CID mapping + confidence (CID mapping
  unit-tested against an in-memory CMap hashtable, independent of PDF embedding); end-to-end goldens
  (simple/flate/objstm/multipage); diagnostics for image-only / encrypted / low-confidence;
  `Get-PDFContent` default-string-vs-`-Detailed`, warnings, OcrFallback invocation (incl. the
  empty-after-stripping-`0x0C` trigger), pipeline input; `Convert-PDFtoMD` proven Word-COM-free (mock
  `Invoke-GenAIRestCall`).

## Implementation sequencing (tracer-bullet)

1. **Skeleton + simple path:** `Expand-PDFStream` (FlateDecode), `Read-PDFTokens`,
   `ConvertFrom-PDFContent`, minimal `Read-PDFCrossReference` (classic table + brute-force), simple
   WinAnsi `Resolve-PDFFont`, `ConvertFrom-PDFDocument`, `Get-PDFContent`. End-to-end on
   `simple-text.pdf` + `flate-text.pdf` + `multipage.pdf`. **This already replaces Word COM for the
   80% case.**
2. **PDF 1.5+ structures:** xref streams + ObjStm in `Read-PDFCrossReference`/`Get-PDFObject`;
   predictors in `Expand-PDFStream`. Pass `objstm-xrefstream.pdf`.
3. **Fonts:** `/Differences`, `/ToUnicode`, Type0/CID in `Resolve-PDFFont` + confidence. Pass
   `differences-encoding.pdf`, `tounicode-cid.pdf`.
4. **Edge detection + OCR seam:** image-only + encrypted detection, `-OcrFallback`, diagnostics.
   Pass `image-only.pdf`, `encrypted-marker.pdf`.
5. **Rewire `Convert-PDFtoMD`** to the engine; remove Word COM. Pass `Public.PDFtoMD.Tests.ps1`.

## Open questions / risks

- **Layout fidelity:** position-based line/space heuristics will not perfectly reconstruct multi-
  column or tabular reading order. Accepted for v1; revisit if downstream AI summaries suffer.
- **Glyph-name table size:** the embedded AGL subset must be large enough for WinAnsi/Standard +
  common Differences without bloating the source. Start with WinAnsi/Standard coverage; extend as
  fixtures demand.
- **Predictor coverage:** PNG predictors (most common in xref/ObjStm streams) are required for
  Stage 2; TIFF predictor is rarer — implement PNG first, add TIFF if a fixture needs it.
- **Encryption is a known gap:** v1 only detects. A future stage implementing the Standard Security
  Handler (RC4+MD5, then AES+SHA-256, decrypt-before-inflate) is the largest deferred piece.

## References

- Deep-research report, 2026-06-16 (this session): pure-PowerShell PDF feasibility, 22 verified
  claims.
- [MS Learn — DeflateStream](https://learn.microsoft.com/en-us/dotnet/api/system.io.compression.deflatestream)
- [blog.dotnetframework.org — DeflateStream + extraction](https://blog.dotnetframework.org/2021/05/31/high-performance-extraction-of-unstructured-text-from-a-pdf-in-c/)
- [vortexau gist — native PowerShell DEFLATE](https://gist.github.com/vortexau/13de5b6f9e46cf419f1540753c573206)
- [shreevatsa — PDF structure walkthrough](https://shreevatsa.github.io/site/pdf-structure.html)
- [qpdf — object streams](https://qpdf.readthedocs.io/en/stable/object-streams.html)
- [llamaindex — why reading PDFs is hard](https://www.llamaindex.ai/blog/why-reading-pdfs-is-hard)
