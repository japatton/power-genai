# Design — Live `/` slash-command autocomplete dropdown

**Status:** ✅ Implemented 2026-06-17 (TUI path). First item on the
[Claude Code parity](./claude-code-parity.md) list. Shipped with 26 unit tests
(`tests/Private.TuiAutocomplete.Tests.ps1`); full suite green (500), lint clean.

Classic line mode still uses its existing Tab/LCP + 2nd-Tab-list behaviour (a follow-up can mirror
the dropdown there). The notes below are the as-built design.

## Goal

When the user types `/` at the start of the input line in the **TUI**, a dropdown appears directly
above the input row listing the matching slash commands with their descriptions. It filters live as
they type, the highlighted row moves with Up/Down, and **Tab** or **Enter** accepts the highlight.
**Esc** dismisses it. This mirrors the Claude Code CLI command picker.

Scope is the **TUI path** (the default UI). Classic line mode (`Read-GenAILine`) keeps its current
Tab/LCP + 2nd-Tab-list behaviour for now (a follow-up can mirror the dropdown there).

## Architecture fit

The TUI is a pure pipeline: `Convert-GenAITuiEvent → Update-GenAITuiState → Get-GenAITuiFrame →
Get-GenAITuiRowDiff`. The dropdown slots in as:

- **State** — a new `Autocomplete` field on the TUI state (popup visibility, the candidate list, and
  the selected index). Candidates are computed by the **reducer** (which has the command registry via
  `Context`) so the **frame composer stays pure** and registry-free — it just renders what's in state.
- **Events** — when the popup is visible, a few keys change meaning (Up/Down navigate the list,
  Tab/Enter accept, Esc dismisses). That re-mapping happens in `Convert-GenAITuiEvent` (it already
  receives `State`, so it can check `Autocomplete.Visible`). This keeps `Step-GenAILineEditor`
  **untouched** — no risk to the existing editor/vim behaviour.
- **Render** — `Get-GenAITuiFrame` overlays the candidate rows just above the input row, keeping the
  frame exactly `State.Height` rows so the diff/render layer is unchanged.

### State shape

Add to the initial TUI state in `Invoke-GenAITuiLoop.ps1` (alongside `Input`, `Selection`, …):

```powershell
Autocomplete = @{
    Visible    = $false
    Candidates = @()     # @( @{ Name='model'; Description='Switch the active model'; Type='Action' }, … )
    Selected   = 0       # index into Candidates
}
```

### Context: descriptions, not just names

`Update-GenAITuiState` currently gets `Context = @{ History; CommandNames }`. The dropdown needs
descriptions too. Extend the context built in `Invoke-GenAITuiLoop` (where `CommandNames` is already
derived from `$script:GenAISlashCommands.Keys`) with a parallel metadata map, e.g.
`CommandMeta = @{ name = @{ Description; Type } }`, read straight from
`$script:GenAISlashCommands`. The reducer stays pure w.r.t. injected context.

## Touch points

| File | Change |
|---|---|
| `Private/Invoke-GenAITuiLoop.ps1` | Add `Autocomplete` to initial state; add `CommandMeta` to the `Context` passed into `Update-GenAITuiState`. |
| `Private/Update-GenAITuiState.ps1` | In `EditorKey`, after `Step-GenAILineEditor`, recompute `Autocomplete` from `$newInput.Buffer`. Add `CompletionMove` / `CompletionAccept` / `CompletionDismiss` action handlers. |
| `Private/Convert-GenAITuiEvent.ps1` | When `State.Autocomplete.Visible`: map Up/Down→`CompletionMove`, Tab/Enter→`CompletionAccept`, Esc→`CompletionDismiss`. Otherwise unchanged. |
| `Private/Get-GenAITuiFrame.ps1` | When the popup is visible, render candidate rows over the viewport bottom (just above the status/input rows); highlight `Selected` in inverse video. Frame stays `H` rows. |
| `Private/Get-GenAITuiAutocomplete.ps1` *(new, pure)* | `Get-GenAITuiAutocomplete -Buffer <str> -CommandMeta <hash>` → `@{ Visible; Candidates; Selected }`. The single source of the match/visibility rule, unit-tested in isolation. |
| `tests/Tui.Tests.ps1` (or a new `Autocomplete.Tests.ps1`) | Cover the matcher, navigation clamp, accept mutation, and that the frame includes popup rows. |

`Step-GenAILineEditor.ps1`, `Get-GenAITuiRowDiff.ps1`, `Invoke-GenAITuiRender.ps1`,
`Initialize-GenAITuiInput.ps1`: **no changes.**

## Behaviour rules (the matcher)

`Get-GenAITuiAutocomplete` decides visibility from the buffer:

- **Visible when** the buffer matches `^/(\S*)$` (a slash command being typed, no space yet) **and**
  ≥1 command name starts with the partial (case-insensitive). Candidate set =
  `CommandMeta` keys + the built-ins `help`/`exit`/`quit`, prefix-filtered, sorted, deduped — same
  source set Tab completion uses today (`Step-GenAILineEditor` lines 112-114).
- **Hidden when** buffer is empty, doesn't start with `/`, contains a space (command already chosen),
  or no candidates match.
- **`Selected`** is clamped to `[0, Candidates.Count-1]`; recomputing on each keystroke clamps it so a
  shrinking list never points off the end. Reset to 0 when the candidate set changes.
- Cap the rendered list at **`min(8, viewH-1)`** rows; if more match, show a `… N more` affordance on
  the last row (purely cosmetic — typing more narrows it).

## Key handling when visible

| Key | Action | Result |
|---|---|---|
| Up / Down | `CompletionMove` (Dir −1 / +1) | Move `Selected`, wrap or clamp (clamp recommended). |
| Tab / Enter | `CompletionAccept` | Set buffer = `'/' + Candidates[Selected].Name + ' '`, cursor at end, `Visible = $false`. **Enter does NOT submit** while the popup is open — it accepts. |
| Esc | `CompletionDismiss` | `Visible = $false`; buffer unchanged. (Esc with no popup keeps its current meaning.) |
| any printable / Backspace | falls through to `EditorKey` | edits buffer, then the matcher re-runs and the list updates / hides. |

Note the deliberate override: today Up/Down recall input history and Enter submits. Those meanings are
**only** overridden while the popup is visible; the instant it's dismissed (space, Esc, accept, or no
match) they revert. Because the override lives in `Convert-GenAITuiEvent`, the editor reducer never
sees the remapped keys and its history/submit logic is untouched.

## Rendering sketch

```
 … viewport …
 ┌──────────────────────────────┐   ← drawn over the bottom viewport rows
 │ /model      Switch the model  │
 │ /models     List models       │   ← Selected: inverse video
 │ /compact    Summarize history  │
 │ … 5 more                       │
 status row (H-1)
> /mod▏                              ← input row (H), cursor after the typed partial
```

The box is composed in `Get-GenAITuiFrame` by overwriting the viewport rows immediately above the
status row (indices `H-2-K … H-3`), so the status row, input row, and `CursorCol` are unaffected.
Colour-gate the box-drawing the same way the rest of the TUI does (`Test-GenAIColorSupported` /
`POWERGENAI_NOCOLOR`), falling back to a plain indented list.

## Testability

Everything decision-shaped is pure and unit-testable with `InModuleScope PowerGenAI`, no console:

- `Get-GenAITuiAutocomplete` — matcher/visibility/clamp (table-driven over buffers).
- `Update-GenAITuiState` — `CompletionMove`/`Accept`/`Dismiss` mutate state correctly; `EditorKey`
  keeps the popup in sync after typing/backspace.
- `Get-GenAITuiFrame` — when `Autocomplete.Visible`, the returned rows include the candidate lines,
  total row count is still `Height`, and `CursorCol` is unchanged.

The only untested surface is the existing thin native/render layer, which doesn't change.

## Open questions

1. **Trigger position** — only when `/` is the first char (command picker), or also mid-line? Claude
   Code is start-of-line for commands. Recommend start-of-line only (matches the existing regex).
2. **Wrap vs clamp** on Up/Down at the ends — recommend clamp (less surprising).
3. **Classic mode** — leave as-is now, or mirror the dropdown? Recommend a follow-up; the TUI is the
   default and highest-impact surface.
4. **Descriptions width** — truncate to fit `Width`; align the description column or keep it simple
   two-space-separated? Recommend aligned column for the Claude Code look.
