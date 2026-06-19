# Rich (segment) lines: bordered tables + inline-span color — Design

**Date:** 2026-06-18
**Status:** Approved (brainstorm). Next: implementation plan (writing-plans).
**Tracks:** `docs/ui-target.md` items #1 (bordered tables) and #2 (status-glyph / inline-span color);
first of the deferred-items cycles in `docs/claude-code-parity.md`.

## Problem

PowerGenAI's renderer is a strict **one-color-per-line, plain-text** model. `Get-GenAILineColor`
returns a single `ConsoleColor` per line; `Format-AIResponse` (classic/buffered),
`ConvertTo-GenAIStreamLine` (streaming), and the TUI frame all assume `@{ Text=<plain>; Color=<one
name> }`. The TUI frame does width math, wrapping, and selection offsets on the plain `Text`, then
wraps the whole row in one color code.

Two high-impact "feels like Claude Code" gaps need more than one color per line:

1. **Markdown pipe-tables** print as raw `| a | b |` rows instead of bordered, aligned tables.
2. **Inline spans** (inline code, bold, status glyphs) can't be individually colored inside a line.

Both require evolving the line model beyond one color per line.

## Goals

- Render markdown pipe-tables as bordered, aligned, width-fit tables with **colored cell content**.
- Color **inline spans** within a line: inline code, bold, and a small status-glyph vocabulary.
- Keep the change **additive and backward-compatible**: existing single-color lines, code paths, and
  tests are untouched.
- Keep all decision logic **pure and unit-tested**; only the thin TUI render layer stays
  CI-untested.
- Preserve correct **selection and Ctrl+C copy** (copy yields plain text).
- Degrade gracefully to ASCII + monochrome when color/VT is unavailable.

## Non-goals (v1)

- In-cell text wrapping (multi-line table cells). Wide cells **truncate with `…`**.
- Italics and links as colored spans.
- Rewriting already-emitted scrollback (no "raw rows then replace" for streamed tables).
- Markdown beyond what `Get-GenAILineColor` + these spans cover (no nested lists styling, etc.).

## Decisions (resolved in brainstorm)

1. **Segment model + both features in one cycle** — do the renderer refactor and deliver bordered
   tables (with colored cells) and inline-span color together.
2. **Tables during streaming: buffer then render** — accumulate table rows, emit the finished
   bordered table as a block when the table ends. (Brief delay vs raw text is acceptable.)
3. **Strip inline markers for display** — `` `code` `` shows as `code` (cyan); `**bold**` shows as
   `bold` (white). Ctrl+C copies what is shown (the stripped text).
4. **Truncate wide table cells with `…`** — proportional column fit to terminal width; no wrapping.
5. **Inline vocabulary** = inline code + bold + status glyphs (✅✔ green, ⚠️ yellow, ❌✖ red). No
   italics/links in v1.

## Architecture

### The segment-based line model (additive)

A scrollback line today: `@{ Text = <plain>; Color = <ConsoleColor name> }`.

Add an **optional** field:

```
@{ Text = <plain>; Color = <base color>; Segments = @( @{ Text = <plain>; Color = <name> }, ... ) }
```

- The line's plain text equals the concatenation of `Segments[*].Text` (and equals `Text`).
- `Text` is retained as the plain shadow used for **width math, wrapping offsets, selection, and
  copy** — selection stays entirely in plain-text space.
- `Color` is retained as the fallback/base color for any code that doesn't consult `Segments`.
- **If `Segments` is absent, everything renders exactly as today.** This is the backward-compat
  contract: the feature only "lights up" for lines that carry segments.

A single-color line is the degenerate case: one segment whose color is the base color.

### Data flow

```
assistant text / stream chunks
        │
        ▼
ConvertTo-GenAIStreamLine (streaming)  /  Format-AIResponse (classic buffered)
        │   - per completed paragraph line:  Get-GenAIInlineSegment -> Segments
        │   - on a table block:              buffer rows -> Format-GenAITable -> Segments[]
        ▼
$state.Lines  (each item may carry Segments)        [TUI]            [classic: Write-Host per segment]
        │
        ▼
ConvertTo-GenAITuiVisualLine   (segment-aware wrapping; preserves plain-text CharStart/Length)
        │
        ▼
Get-GenAITuiFrame   (render row from Segments + selection inverse-video across segments + width-fit)
        │
        ▼
Get-GenAITuiRowDiff -> Invoke-GenAITuiRender   (unchanged)
```

### Components

| Component | New/Change | Purity | Responsibility |
|---|---|---|---|
| `Get-GenAIInlineSegment` | **new** | pure | One logical line → ordered segments. Parses inline code / bold / status glyphs, strips markers, assigns colors; non-span text gets the passed base color. |
| `Format-GenAITable` | **new** | pure | A parsed pipe-table block (header + rows) → bordered segment-lines. Column-width fit to a target width, ellipsis truncation, header emphasis, Unicode/ASCII border style, colored cell content (delegates cell text to `Get-GenAIInlineSegment`). |
| `Test-GenAITableRow` | **new** | pure | Classify a single line for the table state machine: is it a pipe row, a delimiter row (`|---|---|`), or neither. The stream reducer and `Format-AIResponse` use it to start/stop buffering (a table starts at a pipe row immediately followed by a delimiter row). |
| `ConvertTo-GenAIStreamLine` | change | pure | Add table-block buffering to the reducer state; emit `Segments` for paragraph lines via `Get-GenAIInlineSegment`; emit a table's segment-lines as a block on close/flush. |
| `ConvertTo-GenAITuiVisualLine` | change | pure | Segment-aware wrapping: split a logical line's segments at width boundaries, preserving each visual row's plain `Text`, `Color`, `LineIndex`, `CharStart`, `Length`, **plus** `Segments` for the row. |
| `Get-GenAITuiFrame` | change | pure | Render each viewport row from its `Segments` (per-segment color codes), pad/truncate by **visible** width, and apply the selection inverse-video span across segment boundaries. Falls back to single-color when a row has no `Segments`. |
| `Add-GenAITuiLine` | change | pure-ish | Accept an optional `-Segments`; store it on the line. |
| `Format-AIResponse` | change | impure (Write-Host) | Classic buffered render: table-block buffering over the whole text; render each line segment-by-segment (`-NoNewline` + color). Classic is sunsetting but kept consistent. |
| `Get-GenAILineColor` | unchanged | pure | Still the source of the **base** per-line color (headings, fences, code-block state). Segments layer on top. |

### Border style & degradation

- Default: Unicode light box-drawing — `┌ ─ ┬ ┐  │  ├ ┼ ┤  └ ┴ ┘`; a header separator row; border
  glyphs in DarkGray; header-row cell text emphasized in **White** (body cells keep their inline
  segment colors / base Gray).
- Fallback: ASCII `+ - |` and monochrome when `Test-GenAIColorSupported` is false or
  `$env:POWERGENAI_NOCOLOR` is set (mirrors the existing color gate used elsewhere).

### Width fitting (tables)

- Natural column width = max visible width of any cell in that column (header included).
- If the sum (+ borders/padding) exceeds the target width, shrink columns proportionally down to a
  **minimum** (~3 visible chars), truncating cell text with a trailing `…`.
- If still too wide at minimums, truncate the rendered row to the target width (last resort).
- Target width = TUI content width (classic: console width, default 80).

### Inline parser rules (`Get-GenAIInlineSegment`)

- Input: one line + a base color. Output: `@( @{ Text; Color }, ... )` whose texts concatenate to the
  **display** (marker-stripped) plain text.
- Recognize, in a single left-to-right pass: `` `code` `` → Cyan; `**bold**` → White; status glyphs
  (✅ ✔ → Green, ⚠️ → Yellow, ❌ ✖ → Red). Markers (`` ` ``, `**`) are removed from the emitted text.
- Unmatched/garbage markers (e.g. a lone `` ` ``) are treated as literal text in the base color.
- Inside a fenced code block (base color Cyan), **no inline parsing** — the whole line is one cyan
  segment (code is literal).

### Selection / copy correctness

- `CharStart`/`Length` on visual rows continue to index the **plain** text. Selection math in
  `Get-GenAITuiFrame` and `Get-GenAITuiSelectionText` is unchanged in concept — it maps a plain-char
  range onto the row; rendering then walks segments and applies inverse-video to the covered portion,
  splitting a segment if the selection starts/ends mid-segment.
- Copy (`Get-GenAITuiSelectionText`) returns plain text built from the rows' plain `Text` — unchanged.

## Testing

Pure functions, fully unit-tested with no console:

- `Get-GenAIInlineSegment`: each span type, marker stripping, multiple spans per line, unmatched
  markers, code-block passthrough, base-color fallthrough, plain-text concatenation invariant.
- `Format-GenAITable`: header+delimiter detection, alignment, natural vs fit widths, ellipsis
  truncation, colored cells, Unicode vs ASCII fallback, degenerate tables (1 col, ragged rows).
- `ConvertTo-GenAIStreamLine`: table buffering start/stop, block emitted on close and on `-Flush`,
  inline segments on paragraph lines, non-table text unaffected, fence state still tracked.
- `ConvertTo-GenAITuiVisualLine`: segment-aware wrapping preserves plain offsets and per-row
  segments; a single-color (no-Segments) line wraps as before (regression).
- `Get-GenAITuiFrame`: renders a segmented row with multiple color codes; total row count and visible
  width invariants hold; selection inverse-video spans a segment boundary; no-`Segments` rows render
  exactly as today (regression).

The thin native/render layers (`Invoke-GenAITuiRender`, etc.) remain CI-untested.

## Risks & mitigations

- **Segment-aware wrapping + selection math** is the hardest part (visible-width accounting must
  ignore color codes; selection must split segments). → TDD these first; keep `CharStart`/`Length`
  in plain-text space so existing selection logic mostly carries over.
- **Streaming table buffer** could swallow a table if the block never closes (stream ends mid-table).
  → Emit the buffered table on `-Flush`; if rows are malformed, fall back to emitting them as plain
  lines.
- **Backward compatibility** of the additive `Segments` field. → Every changed renderer branches on
  `Segments` presence; add explicit regression tests for no-`Segments` lines.
- **Scope creep** toward full markdown. → Hard non-goals above; vocabulary is fixed for v1.

## Deploy boundary

All new/changed files are `Private/` (pure helpers) and the shared render path — they ship to IL5 as
part of the module. No new external surface, no network, no execution. `docs/` and `tests/` remain
dev-only.

## Out of scope / future

- In-cell wrapping (multi-line cells), italics/links coloring, full theme integration (a later
  deferred-items cycle — themes will reuse this segment/color layer), and "raw rows then replace"
  live table streaming.
