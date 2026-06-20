# Framed TUI header panel (bordered logo + clock) — Design

**Date:** 2026-06-20
**Status:** Approved (brainstorm). Next: implementation plan (writing-plans).

## Problem

The TUI header is loose chrome: the Sixel robot floats at the top-left (`1;1H`, a 13-col × 3-row
reserved region) with the wordmark/model/battery text flowing to its right and a lone dashed rule
underneath. There is no real border, and no clock. The user wants a clean, finished header — a true
border framing the Sixel logo, and the current time shown.

## Goal

Replace the 3-row loose header with a **6-row framed panel**: an outer box around the whole header, an
inner box tightly framing the Sixel logo, the wordmark + a live `HH:mm` clock in the top border, and
the model/stream/JSON/turns/tokens/battery info reflowed beside the logo. Degrades cleanly without
Sixel, on narrow terminals, and without color.

## Non-goals

- The static pre-TUI startup banner (`Show-GenAIBanner` / `Format-GenAIBanner`, the `[~_~]` ASCII art).
  It is a separate, classic-path artifact; out of scope here (TUI header only — that is where the Sixel
  lives).
- Seconds in the clock (minute resolution chosen — far cheaper repaint cadence).
- New theme roles/colors (reuse existing `separator`/`table-border`/`header-title`/`header-meta`).
- Configurable header height or layout (fixed 6-row panel).

## Decisions (resolved in brainstorm)

1. **Full framed panel** (outer border around the entire header) with an **inner box around the Sixel**.
2. **Clock = `HH:mm`, live**, refreshed once per minute via an idle tick (no per-keystroke cost).
3. **Header height grows 3 → 6 rows**; the Sixel re-scales to a 2-row content area to fit the inner box.
4. **Wordmark + clock in the top border** (titlebar style); info reflows to the 2 logo-height rows.
5. **Scope = TUI header only**; the static startup banner is untouched.

## Architecture

### Geometry — the structural change

Today the frame hardcodes a 3-row header: viewport is rows `4..H-2`, `viewH = H - 5` (3 header + status
+ input), status `H-1`, input `H`. This becomes a **6-row header**:
- Header: rows `1..6`.
- Viewport: rows `7..H-2`, `viewH = H - 8`.
- Status: `H-1`. Input: `H` (unchanged).

To avoid scattered magic numbers, introduce a single header-height value used by all three pure
components. A pure helper `Get-GenAITuiHeaderHeight` returns `6` (a named constant; a function keeps it
mockable/overridable and gives the math one source of truth). The three consumers call it:
- `Get-GenAITuiFrame`: emits 6 header rows; `$viewH = $H - (Get-GenAITuiHeaderHeight) - 2`; viewport
  loop starts at row `headerHeight + 1`.
- `Update-GenAITuiState`: `$viewH = max(8,H) - (Get-GenAITuiHeaderHeight) - 2` everywhere it computes it
  (currently `- 5`).
- `Convert-GenAITuiEvent`: mouse `viewTop = (Get-GenAITuiHeaderHeight) + 1` (was `4`); `viewBottom = H-2`
  unchanged.

`Get-GenAITuiContentWidth` (sidebar split) is unaffected (width, not height).

### The framed panel — `Format-GenAITuiHeaderPanel` (Private, PURE)

A new pure helper builds the 6 header rows so the frame's header section stays readable:
```
Format-GenAITuiHeaderPanel -Header <hashtable> -Width <int> -ColorMap <hashtable>
    -LogoCols <int> -Now <string> -> string[]   # exactly 6 fully-rendered ANSI rows of visible width Width
```
- **Row 1 (titlebar / outer top):** `┌─ PowerGenAI v<ver> ` + dashes + ` <clock> ─┐`, where `<clock>`
  is `Header.Clock` (e.g. `14:32`), right-aligned within the border; wordmark in `header-title`, border
  in `separator`, clock in `header-meta`.
- **Rows 2–5 (outer sides + inner box + info):**
  - Left: outer `│`, then the **inner logo box** occupying `LogoCols` columns — `┌──┐` on row 2,
    `│..│` on rows 3–4 (the Sixel pixels overlay these cells), `└──┘` on row 5.
  - Right of the inner box: the info text, reflowed onto rows 3 and 4 (2 lines): line 1 =
    `Model: … STREAM … JSON … turns …`, line 2 = `tokens … last …s` + the battery span (battery keeps
    its level-role color via the same trailing-span technique as today). Rows 2 and 5 right-area are
    blank padding to the outer `│`.
  - Each row ends with the outer `│` at column `Width-1`.
- **Row 6 (outer bottom):** `└` + dashes + `┘`.
- Every returned row is exactly `Width` visible chars (ANSI excluded), matching the frame's contract.
- When `LogoCols` is 0 (no logo region reserved — no Sixel) the inner box is replaced by the `[~_~]`
  ASCII mascot drawn with box-drawing around it (still a "true border around the logo"), or omitted if
  too narrow (see fallbacks).

`Get-GenAITuiFrame` calls this for rows 1–6 instead of its current inline h1/h2/h3, passing
`Header.Clock`, the resolved `LogoCols`, the color map, and width.

### Sixel — reposition + rescale (`Get-GenAITuiLogo` / `Show-GenAITuiLogo`)

- The logo content area is now **2 text rows** (was 3). `Get-GenAITuiLogo` re-scales the bitmap to fit
  ~2 rows (Scale 3 ≈ 42 px instead of Scale 4 ≈ 56 px) and reports the matching `Cols` reservation
  (recomputed for the new pixel width).
- `Show-GenAITuiLogo` repositions the sixel from `1;1H` to the inner-box content origin (row 3, the
  column just inside the inner-box left border — e.g. col 4 given the outer `│` + space + inner `│`).
  The exact cursor address is derived from the panel layout (outer border col 0, inner box starts a
  fixed offset in), kept in one place so the frame's drawn box and the sixel position agree.
- The inner box is sized to `LogoCols` so the drawn border and the sixel pixels line up.

### Clock — `HH:mm`, live once per minute

- `Update-GenAITuiHeader` sets `$State.Header.Clock = (Get-Date).ToString('HH:mm')` each call (like the
  battery field). Initial `$state.Header.Clock = ''` in the loop's state literal.
- The loop's idle branch (when `Read-GenAITuiEvent` returns `$null`) computes the current `HH:mm`; if it
  differs from the last-rendered clock (`$script:genAILastClock`), it sets `dirty = $true` so the header
  repaints when the minute rolls over. At most one extra repaint per minute; zero churn otherwise.

### Fallbacks

- **No Sixel** (`POWERGENAI_NOSIXEL`, or `Get-GenAITerminalCapability` reports no sixel): `LogoCols`
  stays 0 → the panel renders the inner box with the `[~_~]` ASCII mascot inside (still framed). The
  panel and clock are unaffected.
- **Narrow terminal** (Width below a threshold, e.g. `< 50`): `Format-GenAITuiHeaderPanel` still returns
  exactly the fixed header-height rows, but with a **single-line title** (wordmark + clock, no box) on
  row 1 and blank padded rows below — so the geometry stays fixed (viewport math unchanged) and a
  too-narrow box never renders broken.
- **No color/VT**: box-drawing chars + plain text, no SGR — handled by the existing color gating
  (`$colorMap` present vs absent; `Test-GenAIColorSupported` upstream).

## Testing

Pure + unit-tested, no console:
- `Get-GenAITuiHeaderHeight`: returns 6.
- `Format-GenAITuiHeaderPanel`: returns exactly 6 rows, each exactly `Width` visible chars; row 1
  contains the wordmark + the clock string; the outer corners/edges are box-drawing; the inner box
  frames the logo region (`LogoCols` columns); the info (Model/turns) appears on the inner rows; the
  battery span keeps its level role; `LogoCols=0` → ASCII `[~_~]` fallback inside the box; narrow width →
  single-line fallback.
- `Get-GenAITuiFrame`: total rows still exactly `Height`; viewport content now begins at row
  `headerHeight+1`; the conversation still windows correctly with the smaller `viewH`; status/input rows
  unchanged; existing viewport/selection tests updated for the new offsets.
- `Convert-GenAITuiEvent`: a mouse click at the first viewport row maps to viewport row 0 with the new
  `viewTop` (= 7); clicks in the header region (rows < 7) do not start a selection.
- `Update-GenAITuiState`: scroll/window math uses the new `viewH`; existing tests updated for the height.
- `Update-GenAITuiHeader`: sets `Header.Clock` to `HH:mm` (assert format via a regex; `Get-Date` is real
  but the assertion is format-only, or inject `-Now` if a helper is factored).
- Sixel reposition/rescale (`Show-GenAITuiLogo`, `Get-GenAITuiLogo` pixel output) and the loop idle-tick
  remain CI-untested glue (console/state), verified by module load + full suite.

The header-height change will require updating the row-index expectations in the existing TUI frame /
event / state / sidebar / battery tests — that test churn is expected and part of the work.

## Risks & mitigations

- **Height ripple through the tested pure core** → centralize via `Get-GenAITuiHeaderHeight`; update all
  three consumers and their tests together; the full suite is the backstop.
- **Sixel/box alignment** (drawn border vs pixel position) → derive both the inner-box geometry and the
  `Show-GenAITuiLogo` cursor address from the same layout constants; verify visually on a real terminal.
- **Viewport shrinks by 3 rows** → accepted (user chose the full panel); the fixed header height keeps
  layout stable; small terminals fall back to the single-line header.
- **Clock staleness vs cost** → minute resolution + idle-tick-on-rollover; no per-keystroke repaint.
- **No-sixel / narrow / no-color hosts** → explicit fallbacks, each tested in the pure renderer.

## Deploy boundary

All changes are `Private/` (the panel renderer, header-height helper, frame/event/reducer offset
updates, logo reposition/rescale) + the loop's clock idle-tick — ships to IL5. Local only (Get-Date +
console); no network, no execution. `docs/` and `tests/` remain dev-only.

## Out of scope / future

Static startup-banner rework; seconds/date in the clock; a configurable/compact header height; theming a
dedicated header-border role; animated panel entry.
