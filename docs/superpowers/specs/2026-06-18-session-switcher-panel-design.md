# Session switcher sidebar (Sub-project B) — Design

**Date:** 2026-06-18
**Status:** Approved (brainstorm). Next: implementation plan (writing-plans).
**Parent feature:** persistent switchable sessions (A=core ✅ shipped, B=switcher panel [this spec],
C=launch picker + conversations reconciliation). Builds on Sub-project A
(`2026-06-18-session-core-design.md`) and the segment/theme rendering layers.

## Problem

Sub-project A made sessions switchable by command (`/session switch <name>`). To get the
claude.ai/code "pinned + recents, freely move between them" feel, the TUI needs a **persistent
right-sidebar** listing sessions that you can **navigate and switch from with the keyboard**.

## Goals

- A persistent right-hand **session sidebar** in the TUI: pinned group, then recent group, the active
  session marked, from `Get-GenAISessionList`.
- **Keyboard switching:** a hotkey focuses the panel; arrows move a highlight; Enter switches; Esc
  unfocuses — reusing Sub-project A's `Switch-GenAISessionTo`.
- Implemented in the **pure TUI state machine** (state → frame → diff), with the column-split confined
  and regression-safe: panel-off renders byte-identically to today.
- Decision logic pure and unit-tested; thin native/loop layers inspection-only.

## Non-goals (Sub-project B)

- Mouse-click switching in the sidebar (clean future add).
- Launch-time session picker / resume-or-new prompt and conversations reconciliation (Sub-project C).
- Classic mode (deprecated) — the sidebar is TUI-only; classic keeps `/session` commands only.
- Per-turn session save (a deferred Sub-project C item).

## Decisions (resolved in brainstorm)

1. **Keyboard-interactive** switching (hotkey focus → arrows → Enter; Esc unfocus). No mouse in v1.
2. **Right sidebar, column-split** (the layout chosen earlier), viewport band only.
3. **Default ON** — the sidebar is visible by default in the TUI; `/session panel` toggles it.
4. **Focus hotkey = Ctrl+S** (vk 83, currently unused). If a host traps Ctrl+S for flow control it can
   be changed; document that.
5. **Sidebar width 28**; **auto-hide below ~50 columns** (full-width fallback).

## Architecture

### Visibility vs focus

- **Visible** (`$State.SessionPanel.Visible`): default `$true`; toggled by `/session panel`. When
  visible and the terminal is wide enough, the sidebar renders.
- **Focused** (`$State.SessionPanel.Focused`): default `$false`. Ctrl+S sets it; while focused, the
  arrow/Enter/Esc keys drive the panel instead of the editor. Esc clears focus (panel stays visible).

### Panel state

```
$State.SessionPanel = @{ Visible = $true; Focused = $false; Selected = 0; Width = 28
                         Items = @( @{ Name; WorkingDir; Pinned; Active }, ... ) }
```
- `Items` is a render snapshot derived from `Get-GenAISessionList` + the active session name; it is
  populated at loop init and refreshed after any switch or `/session` mutation (since the panel is
  always visible, not only on focus).
- `Selected` indexes `Items`; set to the active session's index when focus is entered; clamped on move.

### Column-split renderer

When `Visible` and `Width >= 50` (else the sidebar is suppressed → full-width, today's behavior):
- `contentW = Width − Width_panel − 1` where `Width_panel = $State.SessionPanel.Width` (28) and `1` is
  the `│` separator column (rendered in the `separator` role).
- Only the **viewport band** (rows 4..H-2) splits. Header, status, and input rows stay full-width.
- `ConvertTo-GenAITuiVisualLine` wraps the conversation to `contentW` (an added `-Width` value driven
  by the panel state); each viewport screen row = content(`contentW`) + `│` + sidebar cell(`Width_panel`).
- Mouse drag-selection clamps its column to `contentW` (`Convert-GenAITuiEvent`); the wrap-to-`contentW`
  keeps selection offsets consistent.
- The `/`-and-`@` autocomplete dropdown and reverse-search input row overlay **full-width** for their
  moment (the sidebar yields), avoiding clipping — a documented concession.

### Sidebar rendering (pure)

`Format-GenAISessionSidebar -Items <list> -Selected <int> -Focused <bool> -Width <w> -Height <rows>`
→ exactly `Height` strings of exactly `w` visible chars:
- A `SESSIONS` title row.
- A pinned group (items with `Pinned`) then a recent group; a small group label or a blank separator
  between them when both exist.
- Each item: `name` (truncated with `…` to fit), the **active** one marked (e.g. a leading `*`), and —
  only when `Focused` — the `Selected` row in inverse video.
- Blank padding to `Height`; a `+N more` line when items exceed the rows.
- Colors via the role model (`header-title` for the title, `text`/`notice-dim`, `separator`); ASCII/no
  -color degradation inherited from the theme layer.

### Events

- `Convert-GenAITuiEvent`:
  - Ctrl+S (vk 83) **toggles** panel focus: → `SessionPanelFocus` when not focused, → `SessionBlur`
    when already focused. Ignored if the panel is not visible.
  - When `$State.SessionPanel.Focused`: Up(38)/Down(40) → `SessionMove {Dir}`, Enter(13) →
    `SessionActivate`, Esc(27) → `SessionBlur`. **All other keys are ignored** (return `None`) — the
    editor receives no input while the panel has focus, so nav mode is clean; Esc (or Enter) returns
    control to the input line. This check runs FIRST in the Key branch (before the reverse-search and
    autocomplete remaps), and those modes are mutually exclusive with panel focus.
- `Update-GenAITuiState`:
  - `SessionPanelFocus`: if visible, set `Focused=$true`, refresh `Items`, `Selected` = active index.
  - `SessionMove`: clamp `Selected` within `Items`.
  - `SessionActivate`: if `Items[Selected]` is not already active, emit effect
    `@{ Type='SwitchSession'; Name=<selected name> }`; set `Focused=$false`.
  - `SessionBlur`: `Focused=$false`.
  - `SessionPanelToggle`: flip `Visible`.

### Loop wiring

- At init: build `$state.SessionPanel` with `Visible=$true`, `Items` from `Get-GenAISessionList` (+ the
  active session marked).
- Handle the `SwitchSession` effect: call `Save-GenAIActiveSession` + `Switch-GenAISessionTo -Session
  (Import-GenAISession -Name <name>)` (Sub-project A's tested path), then refresh `$state.SessionPanel.Items`
  and force a repaint.
- After any `/session` mutation that changes the list (new/rename/rm/pin), refresh `Items` (the existing
  `/session` command sets `$script:genAITuiForceRepaint`; extend it to also refresh the panel snapshot
  when the TUI is live).

### `/session panel`

A new subcommand on the existing `/session` command: when the TUI is live, toggles
`$script:genAITuiState.SessionPanel.Visible` and forces a repaint; outside the TUI, reports the panel
is TUI-only.

## Testing

Pure, unit-tested, no console:
- `Format-GenAISessionSidebar`: pinned/recent grouping, active mark, focus-highlight only when focused,
  truncation, `+N more` overflow, exact width × height; no-items case.
- `ConvertTo-GenAITuiVisualLine`: wraps to a supplied content width (sidebar reserves columns); the
  no-panel path unchanged (regression).
- `Get-GenAITuiFrame`: with `SessionPanel.Visible`, content rows are `contentW` + `│` + sidebar =
  `Width`, exactly `Height` rows; **panel absent/off → byte-identical to today** (regression);
  narrow-terminal (`Width < 50`) → sidebar suppressed; focus highlight appears only when `Focused`.
- `Convert-GenAITuiEvent`: Ctrl+S → `SessionPanelFocus`; arrows/Enter/Esc map to Session* only when
  `Focused`; otherwise unchanged.
- `Update-GenAITuiState`: focus populates Items + Selected=active; move clamps; activate emits
  `SwitchSession` for a non-active pick and clears focus; toggle flips Visible.
- Selection: mouse column clamps to `contentW` when the panel is visible.

Thin native layer + the loop's `SwitchSession` effect dispatch are inspection-only (the switch itself
is Sub-project A's tested `Switch-GenAISessionTo`).

## Risks & mitigations

- **Column-split correctness** (wrap width, per-row composition, selection clamp must all agree on
  `contentW`): panel-off path unchanged (regression-guarded), `contentW` computed once and threaded,
  narrow-terminal auto-hide prevents broken output.
- **Default-on changes the default TUI layout:** existing frame tests build state WITHOUT a
  `SessionPanel` key → panel not rendered → they stay green; only the live loop sets `Visible=$true`.
- **Ctrl+S flow-control trapping** on some hosts: documented; the hotkey is a single constant easy to
  change. (No mouse dependency.)
- **Mode exclusivity:** panel focus, autocomplete dropdown, and reverse-search must not both capture
  keys; the event remap checks `SessionPanel.Focused` and the others are mutually exclusive (entering
  one clears/*ignores* the others) — tested.

## Deploy boundary

All changes are `Private/` (frame/events/state/sidebar renderer) + the `/session panel` subcommand in
the existing `Public/Set-GenAISession.ps1` + loop wiring — ships to IL5. No network, no execution. The
sidebar is presentation over Sub-project A's registry. `docs/`/`tests/` remain dev-only.

## Out of scope / future

Mouse-click switching, a launch-time picker (C), per-session unread/dirty indicators, drag-to-reorder
pins, and a configurable focus hotkey / sidebar width.
