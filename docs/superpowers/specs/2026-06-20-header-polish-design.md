# Header panel polish — Design

**Date:** 2026-06-20
**Status:** Approved (brainstorm). Next: implementation plan (writing-plans).
**Parent:** refines the just-shipped framed TUI header panel
(`2026-06-20-header-panel-design.md`) after real-terminal review.

## Problem

On a real terminal the framed header has two rough edges: (1) the inner box drawn around the Sixel logo
looks like a redundant/competing border next to the outer panel frame and should go; and (2) the
one-time entry **animation** (a 15-frame diagonal gradient shimmer) is unwanted — the user wants a clean
**static** gradient instead, sourced from the theme. Separately, the Sixel was shrunk (Scale 4 → 3) to
fit the now-removed inner box; with the box gone and the panel height unchanged, the original larger
logo can come back.

## Goals

- Remove the inner box around the Sixel; the logo floats inside the outer panel (no second border).
- Keep the 6-row panel height (no geometry re-shift).
- Replace the entry shimmer animation with a **static, theme-driven** two-color gradient on the wordmark.
- Restore the original **larger Sixel** (Scale 4, Cols 13) now that there is room.

## Non-goals

- Changing the header height / viewport geometry (stays 6 rows; `Get-GenAITuiHeaderHeight` unchanged).
- Touching the static pre-TUI startup banner.
- A configurable gradient direction/animation toggle (static only).
- New gradient behavior beyond the wordmark (only the titlebar wordmark is gradient-colored).

## Decisions (resolved in brainstorm)

1. **Remove the inner box; keep 6 rows** (logo floats, blank rows above/below as the taller logo allows).
2. **Static two-color theme gradient** on the wordmark — `gradient-from`/`gradient-to` theme roles,
   default cyan→magenta (today's colors, just static); themes inherit/override.
3. **Delete the entry shimmer animation** entirely.
4. **Restore the larger Sixel** (Scale 4 / Cols 13) — fits the box-less 6-row panel; nothing else changes.

## Architecture

### Inner-box removal — `Format-GenAITuiHeaderPanel`

The logo region in rows 1–4 stops emitting box-drawing chars. It becomes `LogoCols` **blank** columns
inside the outer `│` (the Sixel pixels overlay them). The per-row composition stays
`│ ` + logoRegion(`LogoCols`) + ` ` + info(`infoW`) + `│` with `infoW = W - LogoCols - 4`, so widths are
unchanged — only the logo-region content changes from `┌──┐`/`│..│`/`└──┘` to spaces. The 6-row panel,
outer border, titlebar, info reflow (lineA/lineB + battery span), and the narrow/no-color fallbacks are
otherwise as today. No-Sixel fallback: the `[~_~]`/`/|_|\` ASCII mascot sits plainly in the logo
columns (centered), no box.

### Restore the larger Sixel — `Get-GenAITuiLogo` / `Show-GenAITuiLogo`

- `Get-GenAITuiLogo`: encode at **Scale 4** (96×56 px ≈ 3 text rows) and return **Cols = 13** — i.e.
  revert the earlier Scale-3/Cols-11 shrink. The bitmap and palette are unchanged.
- `Show-GenAITuiLogo`: position the (now taller, ~3-row) Sixel within the box-less content area — at the
  top-left of the content region just inside the outer border (e.g. screen row 2, col 3, so it spans
  content rows 2–4). The exact cursor address is tuned on re-eyeball; the drawn blank reservation
  (`Header.LogoCols` = 13) and the Sixel pixel width stay in sync.
- The frame already clamps `LogoCols` to `min(Header.LogoCols, W-20)`, so the 13-col reservation is
  width-safe.

### Static theme gradient — `Get-GenAIGradientText`, theme, panel, loop

- **`Get-GenAIGradientText`** gains `-From <int[]>` and `-To <int[]>` RGB endpoint params (defaulting to
  the current cyan `@(59,194,212)` / magenta `@(212,59,180)`), and becomes **static by default**: the
  moving white highlight is applied only when `-Phase` is explicitly ≥ 0 (default `-Phase = -1` → pure
  `From → To` ramp, no highlight). Same `ESC[38;2;r;g;bm` per-char output, `ESC[0m` terminator.
- **Theme:** add `'gradient-from' = @(59,194,212)` and `'gradient-to' = @(212,59,180)` to the `default`
  theme's `Roles` in `Get-GenAIThemeRegistry`. Per the existing `Resolve-GenAITheme` backfill, every
  theme inherits these unless it defines its own; the default thus reproduces today's colors exactly
  (now static). (Built-in themes may set their own pair later; not required here.)
- **Panel:** `Format-GenAITuiHeaderPanel` gains optional `-GradientFrom <int[]>` / `-GradientTo <int[]>`.
  When both are supplied, the titlebar wordmark segment is rendered per-char via
  `Get-GenAIGradientText -From -To` (static) instead of the solid `header-title` SGR. When absent, the
  wordmark stays solid `header-title`. (Clock and the rest of the titlebar are unaffected.)
- **Loop wiring (`Invoke-GenAITuiLoop`):**
  - Read the active theme's gradient endpoints (`$script:genAIActiveTheme.Roles['gradient-from']` /
    `['gradient-to']`) and stash them on the state (`$State.GradientFrom` / `$State.GradientTo`) **only
    when the terminal is TrueColor** (`(Get-GenAITerminalCapability).TrueColor`); otherwise leave them
    unset so the panel renders a solid wordmark (24-bit gradients require TrueColor).
  - The frame passes `$State.GradientFrom`/`$State.GradientTo` through to
    `Format-GenAITuiHeaderPanel`.
  - **Delete the entry-shimmer block** (`if ($caps.TrueColor -and $caps.Anim) { …15-frame loop… } else
    { $dirty = $false }`), replacing it with `$dirty = $false`. The initial frame (already painted just
    above) now carries the static gradient wordmark. `Get-GenAIGradientText`'s only remaining caller is
    the panel.

### Fallbacks

- **Non-TrueColor:** loop leaves the gradient endpoints unset → panel renders the wordmark solid
  `header-title`. (No broken 24-bit codes on 16-color hosts.)
- **No Sixel:** ASCII mascot in the (box-less) logo columns; gradient/clock unaffected.
- **No color / narrow:** existing panel fallbacks unchanged.

## Testing

- `Get-GenAIGradientText`: with `-From -To` and default `-Phase` → a static ramp (first char ≈ From,
  last ≈ To, no white highlight injected); with `-Phase 0.5` → a highlight still appears (back-compat).
- Theme: `(Get-GenAIThemeRegistry)['default'].Roles` contains `gradient-from`/`gradient-to`; a resolved
  theme that doesn't define them inherits the default pair (via `Resolve-GenAITheme`).
- `Format-GenAITuiHeaderPanel`: the inner-box assertion is removed/replaced — the logo region is blank
  (Sixel path) or holds the `[~_~]` mascot (LogoCols=0); when `-GradientFrom`/`-GradientTo` are passed,
  the wordmark carries multiple distinct `38;2;` per-char SGR codes (gradient); when absent, the
  wordmark is the solid `header-title` code. Width/row-count invariants still hold.
- `Get-GenAITuiLogo`: Sixel raster reflects Scale 4 (96×56) and `Cols = 13` (the Sixel test updated back).
- The loop wiring + Sixel reposition stay CI-untested glue (verified by suite + re-eyeball).

## Risks & mitigations

- **Larger logo overflowing the panel** → Scale 4 is the original size that fit a 3-row header; the 6-row
  panel has ≥4 content rows, so it fits with margin; `LogoCols` clamp keeps it width-safe; position tuned
  on re-eyeball.
- **Gradient on non-TrueColor hosts** → gated off (solid wordmark) so no raw 24-bit codes leak.
- **Removing the animation block** → the static frame is already rendered before the deleted block, so
  startup still paints; `$dirty = $false` keeps the loop idle until events.
- **Sixel ↔ blank-reservation alignment** → keep `Get-GenAITuiLogo.Cols` and the
  `Show-GenAITuiLogo` cursor position in sync; re-eyeball after deploy.

## Deploy boundary

All changes are `Private/` (panel renderer, gradient helper, theme registry, logo encode/position, loop
wiring) — ships to IL5. Local only; no network, no execution. `docs/`/`tests/` dev-only.

## Out of scope / future

Per-theme gradient pairs for the non-default built-ins; gradient on other header elements; a
configurable header height; restoring an (opt-in) animated entry.
