# Deep-teal background behind the TUI header & session sidebar — Design

**Date:** 2026-06-29
**Status:** Approved (brainstorm). Next: implementation plan (writing-plans).
**Branch:** `feature/teal-panel-bg` (off `main`).

## Problem

The TUI's two "chrome" regions — the framed **header panel** (the wordmark/logo banner across the top,
`Format-GenAITuiHeaderPanel`) and the **session sidebar** column (`Format-GenAISessionSidebar`, composed in
`Get-GenAITuiFrame`) — render foreground-only colored text on the terminal's default background, so they
blend visually into the chat viewport. We want to set a **deep, muted teal background** behind those two
panels to distinguish them as chrome, while keeping the existing foreground text exactly as-is.

The color system today is **foreground-only**: `Get-GenAIThemeColorMap` maps each semantic role to a
foreground SGR (`38;2;r;g;b` on truecolor, or a 4-bit foreground code). There is no background concept.

## Goals

- A deep muted teal background behind the **TUI header panel** and the **session sidebar** (border, text,
  and padding cells), with the current foreground text unchanged.
- Implemented the idiomatic way: a new semantic theme role, retunable in one place, consistent with the
  role-based theme architecture.
- Pure renderers stay pure and unit-tested; the native draw path is untouched.

## Non-goals

- Tinting any other region (chat viewport, status row, input row, autocomplete popup) — those stay on the
  default background.
- Changing foreground text colors (the user chose "deep teal, keep text as-is").
- A general background-fill primitive in the render core (YAGNI for two regions).
- Backgrounds behind the *startup* banner or the *launch* session picker (out of scope — those are
  unbordered plain-text surfaces; this is the live TUI only).

## Decisions (resolved in brainstorm)

1. **New role `panel-bg`**, default deep teal **`RGB(14,59,59)`** (`#0E3B3B`). Applied behind both panels.
2. **Deep teal, text unchanged** (not a light teal) — avoids any contrast/readability change.
3. **Theme behavior:** `default` defines `panel-bg`; `nord` and `solarized-dark` inherit it (harmonizes on
   dark themes) via `Resolve-GenAITheme`'s missing-role→default inheritance. The accessibility themes
   **`mono`** and **`high-contrast`** get an explicit **neutral** `panel-bg` (matching their own base
   background tone, i.e. effectively no tint) so contrast is not harmed.
4. **Separator `│`** between the sidebar and chat stays the neutral divider (not tinted).
5. **Capability:** the TUI runs only in color (NOCOLOR → Unsupported → headless), so there is no plain-TUI
   case. Truecolor → exact teal (`48;2;…`); non-truecolor → nearest-16 background.

## Architecture

### Theme role + color map

- **`Get-GenAIThemeRegistry`** — add `panel-bg = @(14,59,59)` to the `default` theme's roles; add an
  explicit neutral `panel-bg` to `mono` and `high-contrast` (their background tone).
- **`Get-GenAIThemeColorMap`** — branch on the role name: a role ending in `-bg` emits a **background**
  sequence instead of a foreground one:
  - truecolor → `48;2;r;g;b`
  - canonical-RGB exact match → that ConsoleColor's 4-bit code **+ 10** (foreground→background offset)
  - otherwise → `ConvertTo-GenAINearest16` code **+ 10** (its 4-bit background form)
  Foreground roles are emitted exactly as today.

### Applying the background

A row in these panels is composed from many `ESC[<code>m <text> ESC[0m` segments; a naive full reset
(`ESC[0m`) between segments would clear the background mid-row. The renderers apply the panel background so
it persists across the whole row:

- **`Format-GenAITuiHeaderPanel`** — each of the 5 header rows is emitted with `panel-bg` set for the full
  width (border + text + padding). The per-segment emission sets the **foreground** without a full reset
  (re-asserting the background as needed) and does a single full reset at row end; the gradient wordmark
  (its own per-char SGR) gets the background wrapped around it. When the color map has no `panel-bg`, the
  output is byte-identical to today (regression guard).
- **`Get-GenAITuiFrame`** (the `$composeRow` sidebar path) — the sidebar column cells (the title row, item
  rows, blank filler rows, and the `+N more` row) carry `panel-bg` across their padded width. The
  focused-row inverse-video highlight stays inverse. The `│` separator keeps its own `separator` color (no
  tint). The chat content half of each split row is unchanged.

## Data flow

`Resolve-GenAITheme` → `Get-GenAIThemeColorMap` (now yields a `48;…` value for `panel-bg`) →
`Get-GenAITuiFrame` builds the map once into `$State.ColorMap` → `Format-GenAITuiHeaderPanel` tints the 5
header rows; `$composeRow` tints the sidebar cells → the existing row-diff (`Get-GenAITuiRowDiff` /
`Invoke-GenAITuiRender`) repaints the changed rows. No render-core change.

## Error handling / edge cases

- **No `panel-bg` in the map** (e.g. a user theme without it that somehow doesn't inherit) → renderers skip
  the background and behave exactly as today.
- **Non-truecolor host** → nearest-16 background; still a visible teal-ish tint, never a crash.
- **Narrow header fallback** (`Format-GenAITuiHeaderPanel`'s single-line small-width branch) → the
  background still applies to the padded title rows.
- **Inverse highlight on the sidebar** → inverse video composes over the tint; left as inverse (acceptable;
  it is a transient focus state).

## Testing

- **`Get-GenAIThemeColorMap`:** a `-bg` role yields `48;2;r;g;b` on truecolor and the nearest-16 background
  form (fg-code + 10) otherwise; foreground roles are unchanged.
- **`Format-GenAITuiHeaderPanel`:** with `panel-bg` in the map, all 5 rows contain the background code and
  the foreground wordmark/info/border survive; **without** `panel-bg`, output is byte-identical to the
  pre-change rendering (regression guard).
- **`Get-GenAITuiFrame`:** sidebar cells carry the background; the chat viewport, status, and input rows do
  **not** contain it (assert the teal code is absent there); the `│` separator is not tinted.
- **`Get-GenAIThemeRegistry`:** `default.panel-bg == (14,59,59)`; `mono` and `high-contrast` define their
  own neutral `panel-bg`.
- All renderers are pure → fully unit-testable with no console. Full Pester suite + lint: **0 Error-severity**.

## Governance / deploy (IL5)

All `Private/` PowerShell (theme + pure renderers); no binaries, no native changes, no new dependencies.
Ships to IL5.

## Out of scope / future

- Per-region or user-configurable panel colors beyond the theme role.
- Tinting the startup banner / launch picker.
- A general filled-panel primitive.
