# Session finishing (Sub-project C) — Design

**Date:** 2026-06-19
**Status:** Approved (brainstorm). Next: implementation plan (writing-plans).
**Parent feature:** persistent, switchable sessions (A=core ✅, B=switcher sidebar ✅, C=this spec).
C finishes the epic: a launch-time picker, graceful deprecation of the old conversation commands,
session crash-safety/hardening, and the deferred Sub-project B cleanups. Builds on
`2026-06-18-session-core-design.md` and `2026-06-18-session-switcher-panel-design.md`.

## Problem

Sub-projects A+B made sessions the primary, switchable unit of work with a TUI sidebar. Three loose
ends remain: (1) startup silently auto-resumes the most-recently-used session — no way to choose at
launch (the claude.ai/code experience the user wants); (2) the old conversation store
(`/save`/`/load`/`/conversations`/`/resume`/`/history` over `conversations\`) now overlaps sessions
and confuses the model of persistence; (3) sessions persist only on exit/switch (a crash loses the
whole session), plus a few logged minors. This sub-project closes all of them.

## Goals

- A **launch-time session picker**: an interactive chooser at startup (resume recent / pick / new),
  most-recent preselected, with a headless and env opt-out.
- **Graceful deprecation** of the conversation commands: they keep working but announce the `/session`
  replacement and stop being advertised.
- **Crash-safety**: persist the active session after every AI turn; harden the session sort.
- **Sub-project B cleanups** (M1/M2/m-a) folded in.
- Decision logic **pure and unit-tested**; thin interactive/startup glue CI-untested per convention.

## Non-goals

- Migrating the `conversations\` store into the session registry (deprecation is notice-only; the old
  store stays readable/writable; no data movement).
- Removing the conversation commands now (they are marked deprecated for removal in a later version).
- A mid-session picker UI (the sidebar from B already covers in-session switching).
- Picker management actions (rename/delete/pin) — those remain `/session` subcommands. The picker does
  resume / new / quit only.

## Decisions (resolved in brainstorm)

1. **Picker appears always when ≥1 session exists**, most-recent preselected; Enter resumes. 0 sessions
   → create `default` bound to launch cwd and launch (nothing to pick). Opt out via
   `$env:POWERGENAI_NO_PICKER` (auto-resume most-recent). Headless (`-Prompt`) never shows it.
2. **Conversation commands: deprecate gracefully** — notice on use + hidden from `/help` and the slash
   dropdown; still runnable; old store untouched.
3. **Crash-safety = per-turn `Save-GenAIActiveSession`** (TUI + classic), plus a parsed-datetime sort.
4. **m-a = remove the dead `SessionPanelToggle` reducer case**; `/session panel` clears `Focused` when
   it hides the panel.

## Architecture

### Thread A — launch-time session picker

Pre-loop interactive screen rendered on the normal console (BEFORE `Enter-GenAITui`'s alt-screen),
following the project's pure-core / thin-shell split.

**Picker state shape:**
```
@{ Items = @( @{ Name; WorkingDir; Pinned; LastUsed; Active } ... )
   Selected = <int>           # index into Items, or Items.Count for the '+ New session' entry
   Mode = 'list' | 'name'     # 'name' = inline name-entry sub-state for a new session
   NameInput = '<string>' }   # buffer while Mode='name'
```

**Pure helpers (Private):**
- `Format-GenAISessionPicker -Items <array> -Selected <int> -Mode <string> -NameInput <string> ->
  string[]` — renders: a title line, one row per session (`* ` active marker, name, working dir,
  relative last-used), a trailing `+ New session…` row, and a footer hint
  (`[Enter] resume  [↑↓] pick  [n] new  [q] quit`). In `name` mode it renders the name prompt line
  (`New session name: <NameInput>▏`). Returns plain text rows (the thin layer colorizes/prints).
- `Step-GenAISessionPicker -State <hashtable> -Key <hashtable> -> @{ State; Result }` — pure reducer
  over a key descriptor (`@{ Vk; Char }`). In `list` mode: Up/Down clamp `Selected` over
  `0..Items.Count` (last index = New); Enter → if on a session `Result=@{Action='resume';Name=…}`,
  if on New → switch to `name` mode (no Result yet); `n` → `name` mode; `q`/Esc →
  `Result=@{Action='quit'}`. In `name` mode: printable chars append to `NameInput`, Backspace trims,
  Enter with non-empty → `Result=@{Action='new';Name=<trimmed>}`, Esc → back to `list`. Returns
  `Result=$null` until an action is committed.

**Thin shell (Private, CI-untested):**
- `Show-GenAISessionPicker -> @{ Action='resume'; Name } | @{ Action='new'; Name } | @{ Action='quit' }`
  — builds `Items` from `Get-GenAISessionList` (+ active name), loops `[Console]::ReadKey($true)`,
  feeds keys to `Step-GenAISessionPicker`, reprints via `Format-GenAISessionPicker` until a `Result`
  is returned. Colour/VT-gated like the banner; degrades to a numbered plain-text prompt if VT is
  unavailable.

**Startup wiring (`Start-GenAIChat`, replacing lines ~98-108):**
```
if (headless -or $env:POWERGENAI_NO_PICKER -or sessions.Count -eq 0) {
    <today's behavior: resume most-recent, else create 'default'>
} else {
    $r = Show-GenAISessionPicker
    switch ($r.Action) {
        'resume' { Switch-GenAISessionTo (Import-GenAISession -Name $r.Name) }
        'new'    { $rec = New-GenAISessionRecord -Name $r.Name -WorkingDir (cwd) -Model $Model -Now (now);
                   Save-GenAISession $rec; Switch-GenAISessionTo $rec }
        'quit'   { return }   # graceful exit before the loop
    }
}
```
The picker runs once per launch on the normal terminal; the existing session-state init that must
precede the TUI loop (the init-order regression from A) stays intact.

### Thread B — conversation-command deprecation

- `Register-GenAISlashCommand` gains an optional `[switch]$Deprecated`; the registry entry stores
  `Deprecated = $true`. The six top-level conversation commands register with it: `save`
  (`Save-GenAIConversation`), `load`/`conversations` (`Import-GenAIConversation`), `resume`
  (`Resume-GenAIConversation`), `history` (`Search-GenAIConversation`), and `rename`
  (`Rename-GenAIConversation`). The `/session rename` **subcommand** is part of `Set-GenAISession`,
  not a separately registered command, so it is unaffected.
- On use, each deprecated command prints one `notice-warn` line naming the `/session` replacement
  (e.g. "/save is deprecated — use /session new <name>; sessions persist automatically."), then runs
  unchanged.
- `/help` (the TUI help block in `Invoke-GenAITuiLoop` and any classic help listing) skips entries
  whose registry `Deprecated` is set. The `/` slash dropdown (`Get-GenAITuiCompletionState` /
  `Get-GenAITuiCompletion…`) likewise filters them out. Typing the full command still resolves and
  runs it (dispatch is unchanged).

### Thread C — crash-safety + hardening

- **Per-turn save:** after each completed AI turn, call `Save-GenAIActiveSession`. In
  `Invoke-GenAITuiLoop` this goes right after the header/turn bookkeeping for both the plain-message
  turn and the Prompt-command turn; in the classic loop, after its AI turn. No-op when no active
  session. Cost: one `session.json` write per turn.
- **`LastUsed` sort hardening:** `Get-GenAISessionList` sorts Pinned desc, then by a parsed
  `[datetime]` of `LastUsed` (descending), with `[datetime]::MinValue` for missing/unparseable values,
  instead of the current raw-string sort. A pure helper (`ConvertTo-GenAISessionSortKey` or inline
  parse) keeps it testable.
- **`new` double-save:** remove the redundant `Save-GenAISession -Session $rec` in `/session new`
  (the immediately-following `Switch-GenAISessionTo` already persists the record with updated
  `LastUsed`).

### Thread D — Sub-project B cleanups

- **M1:** add an exact `Width=50` assertion to `Private.TuiContentWidth.Tests.ps1`
  (visible panel, `Width=50` → `50 - 28 - 1 = 21`).
- **M2:** introduce a single panel-width default (28) — a script-scoped constant or one helper — and
  reference it from the loop init and the `Get-GenAITuiContentWidth` fallback (and the
  `Format-GenAISessionSidebar` param default), removing the scattered literal.
- **m-a:** delete the unreachable `SessionPanelToggle` case in `Update-GenAITuiState` and its unit
  test; update `/session panel` (in `Set-GenAISession`) to also clear
  `$script:genAITuiState.SessionPanel.Focused` when it sets `Visible = $false`.

## Testing

Pure + IO-via-mock, no network/host/console:
- `Format-GenAISessionPicker`: list rendering (active marker, working dir, relative time, New row,
  footer); `name` mode renders the prompt + buffer; empty list still shows the New row.
- `Step-GenAISessionPicker`: Up/Down clamp over `0..Count` (New is last); Enter on a session →
  resume Result; Enter/`n` on New → `name` mode; in `name` mode typing/backspace edits `NameInput`,
  Enter (non-empty) → new Result, Esc → back to list; `q`/Esc in list → quit Result.
- Deprecation: `Register-GenAISlashCommand -Deprecated` sets the flag; `/help` and the dropdown
  filter omit flagged commands; a deprecated command still dispatches and prints its notice
  (assert via mocked `Write-Host`/output capture).
- Hardened sort: records with mixed/missing/garbage `LastUsed` sort newest-first with pinned on top;
  tolerates a bad value without throwing.
- `new` double-save removed: `/session new` writes the record exactly once (assert via a `Save-…`
  spy / call count) and the session is still correctly created + switched.
- M1 boundary test; m-a: the toggle case is gone (its test removed) and `/session panel` hiding
  clears `Focused` (assert against a live `$script:genAITuiState`).

Thin layers — `Show-GenAISessionPicker` (ReadKey/print) and the `Start-GenAIChat` picker wiring —
stay CI-untested; verified by clean module import + the full suite. The existing `Start-GenAIChat`
init-order regression test (with the TUI loop mocked) must still pass; the picker path is gated so
those tests (headless / no real console) skip it.

## Risks & mitigations

- **Startup friction (picker every launch):** Enter resumes in one keypress, most-recent preselected;
  `POWERGENAI_NO_PICKER` restores silent auto-resume; headless never shows it. Existing startup tests
  bypass it via the headless/no-picker gate.
- **Picker before the alt-screen:** rendered on the normal console with simple reprints; no alt-screen
  ownership, so it can't corrupt the later TUI. VT-gated with a plain-text fallback.
- **Per-turn write cost / partial write on crash:** one small JSON write per turn; `Save-GenAISession`
  already writes atomically enough for this store (same path as A). Acceptable for crash-safety.
- **Deprecation hiding a command users rely on:** commands still run when typed and the notice names
  the replacement; nothing is removed or made unreadable in this cycle.
- **m-a removing tested code:** the `SessionPanelToggle` case is provably unreachable (no event or
  command dispatches it); removing it + its test deletes dead code, and `/session panel` retains the
  one behavior that mattered (clear Focused on hide).

## Deploy boundary

All changes are `Private/` (picker pure helpers + thin shell, sort hardening, reducer cleanup) +
`Public/` command edits (conversation deprecation notices, `/session new`/`panel`) + `Start-GenAIChat`
startup wiring — ships to IL5. The `Register-GenAISlashCommand -Deprecated` switch is an internal
helper change. No network; the picker and deprecated commands are human-driven only; no code
execution. `docs/`/`tests/` remain dev-only.

## Out of scope / future

`conversations\` → session migration; actual removal of the deprecated commands; picker management
actions; per-session unread/dirty indicators; exporting/importing a session.
