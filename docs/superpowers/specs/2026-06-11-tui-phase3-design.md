# TUI Phase 3 — Visuals Design (spinner, shimmer, sixel mascot, streaming fix)

**Date:** 2026-06-11
**Status:** Approved
**Goal:** The visuals finale of the three-phase TUI program: incremental streaming render (a
Phase 1/2 latent gap), a thinking spinner in the status row, a one-time gradient shimmer over
the header wordmark, the pixel-art robot mascot as a sixel in the TUI header, and drag
auto-scroll. Phases 1 (82c5cfe) and 2 (545c1ab) are merged.

## Decisions made by the user

- Sixel renders INSIDE the TUI header (not the pre-TUI banner moment) — engineered via a
  reserved column region + re-emit protocol (below).
- The logo is the pixel-art `[~_~]`-descended robot, iterated to **v5** with the user:
  antennae with cyan tips, framed head with side bolts, square LED eyes with a dim-teal glow
  halo, four-segment grille mouth one row above the jawline, all centered on the 11.5 axis.
  Three-color palette. The canonical bitmap is in this spec; no asset file ships — a pure
  PowerShell sixel encoder renders it at startup.
- Mouse polish (drag auto-scroll on idle ticks) is IN scope.
- The streaming fix is in scope as Task 1 (the TUI currently buffers a whole reply and paints
  at turn end because the OnLine callback only appends; classic streams line-by-line).

## Constraints (unchanged)

- IL5: single gateway path; no generated-code execution; /buildfeature gates untouched.
  Phase 3 touches NO gateway or buildfeature code.
- Classic mode visuals unchanged (banner stays as-is; spinner/shimmer/sixel are TUI-only).
- Pure pieces fully unit-tested; thread/render glue CI-untested per house convention.
- New env knobs: `POWERGENAI_NOANIM` (spinner+shimmer off), `POWERGENAI_NOSIXEL` (logo off).
  Existing `POWERGENAI_NOCOLOR` implies both (it already forces classic).

## The canonical mascot bitmap (v5)

24 columns x 14 rows. `.` = transparent, `R` = #E24B4A (chassis/grille), `C` = #3BC2D4
(LED cores + antenna tips), `G` = #1E6B78 (eye-glow halo). Rendered at Scale 4 = 96x56 px
(fits the 3-row header at typical cell sizes).

```
.....CC..........CC.....
......R..........R......
..RRRRRRRRRRRRRRRRRRRR..
..RR................RR..
..RR................RR..
..RR.GGGGG....GGGGG.RR..
RRRR.GCCCG....GCCCG.RRRR
RRRR.GCCCG....GCCCG.RRRR
RRRR.GGGGG....GGGGG.RRRR
..RR................RR..
..RR................RR..
..RR.RR..RR..RR..RR.RR..
..RR................RR..
..RRRRRRRRRRRRRRRRRRRR..
```

(Row 6/7 detail: cols 6-8 and 15-17 are `C` cores; cols 5,9,14,18 are `G`; ears/bolts are
cols 0-3 and 20-23 on rows 6-8. Grille row 11: 2-px segments at cols 5,9,13,17.)

## Design

### 1. Incremental streaming render (the fix)

The loop's render bookkeeping moves to script scope: `$script:genAITuiPrevRows` replaces the
loop-local `$prevRows`. The `$appendLine` callback becomes append + render:
`Add-GenAITuiLine` then `$script:genAITuiPrevRows = Invoke-GenAITuiRender -PreviousRows
$script:genAITuiPrevRows -Frame (Get-GenAITuiFrame -State $state)` — each streamed line
paints as it arrives, exactly like classic. The ForceRepaint flag now resets
`$script:genAITuiPrevRows` instead. `Read-GenAIPrompt`'s nested loop keeps its own local
`$prev` + ForceRepaint-on-exit (unchanged, still correct).

### 2. Thinking spinner (status row, thread-with-discipline)

- `Get-GenAISpinnerFrame -Index` (pure, tested): returns the braille frame char from
  `'⠋','⠙','⠹','⠸','⠼','⠴','⠦','⠧','⠇','⠏'` (index modulo 10). File gets a UTF-8 BOM
  (non-ASCII literals).
- `Start-GenAISpinner -Row -Col` (thin): `Start-ThreadJob` writing
  `ESC[?2026h ESC[<Row>;<Col>H ESC[96m<frame> thinking ESC[0m ESC[?2026l` every 80 ms.
  Returns the job (or `$null` when `Start-ThreadJob` is unavailable or Anim is off).
- `Stop-GenAISpinner -Job` (thin): `Stop-Job` + `Remove-Job` guarded; idempotent on `$null`.
- Loop integration: before each `Invoke-GenAIChatTurn`, start the spinner at (status row,
  col 3); the FIRST `OnLine` callback stops it (a `$script:genAITuiSpinnerJob` checked+nulled
  inside `$appendLine`) BEFORE its render; a `finally` around the turn stops it regardless.
  The thread writes only those few cells and never coexists with a main-thread render.

### 3. Gradient shimmer (TUI entry)

- `Get-GenAIGradientText -Text -Phase` (pure, tested): returns the text wrapped in per-char
  24-bit color codes (`ESC[38;2;r;g;bm`), sweeping cyan (59,194,212) -> magenta (212,59,180)
  with a sine highlight whose position is `Phase` (0..1); ends with `ESC[0m`.
- Loop entry, after the first full render, when TrueColor+Anim: 10 frames at 60 ms — each
  writes header row 1's wordmark segment (`PowerGenAI v<ver>` at its known column) via a
  positioned `[Console]::Write`, phases 0.0..1.0, then one normal re-render settles it.
  Total ~0.6 s before the event pump starts.

### 4. Sixel mascot in the header

- `ConvertTo-GenAISixel -Bitmap <string[]> -Palette <hashtable> -Scale <int>` (pure, tested):
  emits `ESC P 0;1;0 q` (P2=1: unset pixels keep the background — transparency), raster
  attributes `"1;1;<W>;<H>`, palette registers `#<n>;2;<r>;<g>;<b>` (RGB scaled 0-100),
  then 6-pixel bands per color with run-length encoding (`!<count><ch>`, `$` carriage return
  between colors, `-` between bands), terminated `ESC \`. Scale expands each bitmap cell to
  Scale x Scale pixels. Golden-string tested on a tiny 2x2 two-color bitmap plus structural
  tests (header/terminator/palette count) on the mascot.
- `Get-GenAITuiLogo` (thin wrapper + data): holds the v5 bitmap + palette as source literals,
  returns `@{ Sixel = <cached encoded string>; Cols = 13 }` (96 px / ~8 px cells + margin),
  cached in `$script:genAITuiLogoSixel`.
- Frame composer: when `Header.LogoCols -gt 0`, header rows 1-3 pad their text to
  `W - LogoCols` then space-fill the logo region (text can never overwrite pixels).
- Loop: sets `Header.LogoCols` from `Get-GenAITerminalCapability` at init (0 when Sixel off).
  After ANY render where the new frame's rows 0-2 differ from the previously rendered rows
  0-2 (three string compares; also after full repaints), the loop re-emits the cached sixel
  at `ESC[1;<W-LogoCols+1>H` and reparks the cursor. Keystroke/scroll renders never touch
  header rows, so no flicker in normal use; turn/badge updates and resizes re-emit (~few KB).
- Honest caveat: a WT build without sixel support would print garbage once — `POWERGENAI_NOSIXEL`
  is the documented escape hatch; the gate already requires `WT_SESSION`.

### 5. Drag auto-scroll

- `Selection` gains `EdgeDir` (0 | -1 up | +1 down) and `LastCol`. The reducer's
  `SelectExtend` records them (EdgeUp -> -1, EdgeDown -> +1, else 0); `SelectEnd` and
  `ClearSelection` zero `EdgeDir`. (Pure, tested.)
- Loop: on the idle tick (the existing 100 ms `$null` event), when `Selection.Dragging` and
  `EdgeDir -ne 0`, synthesize the same `SelectExtend` action (`Row` = -1 or viewH, `Col` =
  `LastCol`, matching Edge flags) through the reducer and mark dirty — held drags at the
  viewport edge scroll continuously.

### 6. Capability gate

`Get-GenAITerminalCapability` (pure given env, tested via env manipulation in-module):
returns `@{ TrueColor; Sixel; Anim }` — TrueColor = `WT_SESSION` set or `COLORTERM` eq
'truecolor'; Sixel = `WT_SESSION` set and `POWERGENAI_NOSIXEL` unset; Anim =
`POWERGENAI_NOANIM` and `POWERGENAI_NOCOLOR` both unset. Cached per session in
`$script:genAITuiCaps` by the loop (helper itself is uncached/pure).

## Components

| File | Change |
|---|---|
| `Private/Get-GenAITerminalCapability.ps1` | NEW — pure env-driven gate |
| `Private/Get-GenAIGradientText.ps1` | NEW — pure 24-bit gradient text |
| `Private/Get-GenAISpinnerFrame.ps1` | NEW — pure braille frames (BOM) |
| `Private/Start-GenAISpinner.ps1` | NEW — Start/Stop-GenAISpinner (thin, ThreadJob) |
| `Private/ConvertTo-GenAISixel.ps1` | NEW — pure sixel encoder |
| `Private/Get-GenAITuiLogo.ps1` | NEW — v5 bitmap + palette + cached encode + Cols |
| `Private/Get-GenAITuiFrame.ps1` | MOD — header rows reserve LogoCols |
| `Private/Update-GenAITuiState.ps1` | MOD — SelectExtend records EdgeDir/LastCol; resets |
| `Private/Invoke-GenAITuiLoop.ps1` | MOD — script-scope prevRows + incremental OnLine render; spinner around turns; shimmer at entry; sixel emit protocol; auto-scroll tick; caps init |
| `tests/Private.TuiCapability.Tests.ps1` | NEW |
| `tests/Private.TuiVisualHelpers.Tests.ps1` | NEW — gradient + spinner frames |
| `tests/Private.Sixel.Tests.ps1` | NEW — encoder golden + structural |
| `tests/Private.TuiFrame.Tests.ps1` | MOD — LogoCols reservation tests |
| `tests/Private.TuiState.Tests.ps1` | MOD — EdgeDir/LastCol tests |
| `CLAUDE.md` | MOD — Phase 3 notes |

## Testing strategy

- Capability matrix: WT_SESSION/COLORTERM/NOSIXEL/NOANIM/NOCOLOR combinations.
- Gradient: contains `ESC[38;2;` runs, one per char, reset at end, deterministic per Phase.
- Spinner frames: 10 distinct chars, modulo wrap.
- Sixel encoder: golden string for a 2x2 bitmap at Scale 1 (exact match); structural checks
  for the mascot (DCS header with P2=1, raster `"1;1;96;56`, 3 palette entries, `ESC \`
  terminator, only legal sixel chars in the body).
- Frame: LogoCols > 0 shortens header text rows but keeps full Width padding; LogoCols 0 =
  Phase 2 behavior byte-identical (existing tests unchanged).
- Reducer: SelectExtend stores EdgeDir/LastCol; SelectEnd/ClearSelection zero EdgeDir.
- Loop/spinner-thread/shimmer/sixel-emit are thin CI-untested glue; the manual smoke addendum
  (F-J) covers them: F. streamed replies paint line-by-line; G. spinner shows in the status
  row during dead air and never corrupts the frame; H. wordmark shimmers once at entry;
  I. the robot appears top-right, survives turns/resizes, absent with POWERGENAI_NOSIXEL;
  J. holding a drag at the viewport edge scrolls continuously.

## Out of scope

- Classic-mode visual changes (banner untouched); background-color recovery; DA1 sixel
  detection round-trip; animated logo; scrollback persistence; any gateway/buildfeature code.

## Acceptance criteria

1. Full CI green under pwsh; lint at the 5-finding/0-error baseline.
2. The TUI OnLine callback renders incrementally (code-verified in review; smoke F).
3. Sixel encoder unit-proven (golden 2x2 + mascot structural) and the mascot encodes with
   exactly the v5 bitmap/palette in this spec.
4. Capability gate matrix unit-proven; spinner/shimmer/sixel all gate through it (NOANIM
   kills spinner+shimmer; NOSIXEL kills the logo; non-WT hosts get no sixel/truecolor).
5. Frame LogoCols reservation unit-proven with Phase 2 behavior preserved at LogoCols 0.
6. Reducer EdgeDir/LastCol lifecycle unit-proven.
7. IL5 invariants untouched (no gateway/buildfeature diffs); classic mode diff-free except
   shared files' TUI-only branches.
8. Smoke addendum F-J delivered.
