# Header panel polish, round 2 — Design

**Date:** 2026-06-20
**Status:** Approved (brainstorm). Next: implementation plan (writing-plans).
**Parent:** further real-terminal tweaks to the framed TUI header
(`2026-06-20-header-panel-design.md`, `2026-06-20-header-polish-design.md`).

## Problem

Two issues spotted on a real terminal: (1) the Sixel robot is still in its original red/cyan/teal
palette, clashing with the wordmark's cyan→magenta; the user wants the logo to use the wordmark's
cyan/magenta colors. (2) The 6-row panel has a blank row between the content and the bottom border — a
visible gap; the bottom border should move up a row.

## Goals

- Recolor the Sixel robot to the wordmark's cyan/magenta family (two-tone, flat palette swap).
- Drop the trailing blank row so the panel is 5 rows (bottom border immediately under the content),
  removing the bottom gap (and reclaiming one viewport row).

## Non-goals

- A per-pixel/left-to-right gradient on the logo (the user chose flat two-tone, not a gradient).
- Making the logo palette theme-driven (static cyan/magenta; only the wordmark gradient is theme-driven).
- Any other header layout change (titlebar, info reflow, battery, fallbacks stay as-is).

## Decisions (resolved in brainstorm)

1. **Two-tone logo palette:** chassis → magenta, LEDs → cyan, eyes → cyan/magenta blend. Static.
2. **Panel 5 rows** (was 6): remove the bottom blank row; geometry re-points via
   `Get-GenAITuiHeaderHeight` (6 → 5).

## Architecture

### Logo recolor — `Get-GenAITuiLogo`

The robot bitmap (`$script:GenAITuiLogoBitmap`) is unchanged; only `$script:GenAITuiLogoPalette` changes:
```
R = @(212, 59, 180)   # chassis -> magenta  (= wordmark gradient-to)
C = @(59, 194, 212)   # LEDs    -> cyan      (= wordmark gradient-from; unchanged)
G = @(136, 127, 196)  # eyes    -> cyan/magenta midpoint (blended purple)
```
(`@(136,127,196)` = round of the midpoint of cyan `(59,194,212)` and magenta `(212,59,180)`.) The Sixel
is encoded once per session (cached) via `ConvertTo-GenAISixel`; the new palette flows through
automatically. Scale (4) and Cols (13) are unchanged.

### Panel height 6 → 5 — `Get-GenAITuiHeaderHeight` + `Format-GenAITuiHeaderPanel`

- `Get-GenAITuiHeaderHeight` returns **5** (was 6). All viewport geometry derives from it, so the frame
  (`viewH = H - 5 - 2 = H-7`), the reducer (`viewH`), and the event mapper (`viewTop = 5+1 = 6`) adjust
  automatically; the viewport gains one row.
- `Format-GenAITuiHeaderPanel` emits **5 rows** instead of 6 — dropping the trailing blank content row:
  - Row 0: titlebar (outer top border; wordmark + clock).
  - Row 1: logo region (top) + info line A (`Model: … STREAM … JSON … turns …`).
  - Row 2: logo region (mid) + info line B (`tokens … last …s` + battery span).
  - Row 3: logo region (bottom) + blank info.
  - Row 4: outer bottom border.
  The logo region is the same `LogoCols` blank columns (the ~3-row Sixel overlays rows 1–3); the
  no-Sixel ASCII mascot centers in those columns on rows 1–2 (or as it does today, within the content
  rows). The narrow-width fallback still returns exactly the header-height rows (now 5), padded.
  Per-row width math is unchanged (`2 + innerW + 1 + infoW + 1 = W`).
- The Sixel cursor position (`Show-GenAITuiLogo`, `[2;3H]`) is unchanged — the ~3-row logo already spans
  screen rows 2–4, which are now exactly the 3 content rows; the bottom border sits immediately below at
  screen row 5.

## Testing

- `Get-GenAITuiLogo` / `Sixel`: the encoded palette registers reflect the new RGB (magenta/cyan/blend);
  the `Private.Sixel.Tests` expectations for the logo's color values update to the new palette. Raster
  (96×56) and Cols (13) unchanged.
- `Get-GenAITuiHeaderHeight`: returns 5.
- `Format-GenAITuiHeaderPanel`: returns exactly 5 rows, each exactly `Width` visible chars; row 0
  titlebar (wordmark + clock + corners), rows 1–2 carry info A/B (and the battery span on row 2), row 3
  blank info, row 4 bottom border; exactly one outer `┌` and one outer `└`; the gradient-wordmark and
  ascii-mascot/narrow fallbacks still hold. The "6 rows" assertions become "5 rows".
- `Get-GenAITuiFrame` / `Convert-GenAITuiEvent` / `Update-GenAITuiState`: the header is now 5 rows;
  viewport content begins at frame index 5 (screen row 6); `viewH = H-7`; mouse `viewTop = 6`. The
  existing row-offset test expectations update to the new geometry (the same mechanical re-point done for
  the 3→6 change, now 6→5).
- Sixel reposition stays CI-untested glue; verified by module load + suite + re-eyeball.

## Risks & mitigations

- **Geometry re-ripple (6→5)** → centralized in `Get-GenAITuiHeaderHeight`; the three pure consumers
  derive from it; only the test row-offsets and the panel's row count change. Full suite is the backstop.
- **Logo palette / Sixel test** → the only logic change is three RGB values; update the test's expected
  color registers to match.
- **Sixel vertical fit in 5 rows** → the ~3-row logo (screen rows 2–4) now exactly fills the 3 content
  rows with the bottom border at row 5; no overlap. Confirm on re-eyeball.
- **Logo readability in two-tone** → magenta chassis + cyan LEDs + purple eyes keeps the three parts
  distinguishable; re-eyeball to confirm.

## Deploy boundary

All changes are `Private/` (logo palette, header-height constant, panel renderer; frame/event/reducer
already derive from the constant) — ships to IL5. Local only; no network. `docs/`/`tests/` dev-only.

## Out of scope / future

A theme-driven or gradient logo; configurable panel height; further header restyling.
