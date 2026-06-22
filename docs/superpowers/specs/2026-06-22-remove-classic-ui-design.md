# Remove the Classic (line-mode) UI — Design

**Date:** 2026-06-22
**Status:** Approved (brainstorm). Next: implementation plan (writing-plans).

## Problem

PowerGenAI ships two interactive front-ends: the **TUI** (the default — alt-screen,
owned scrollback, mouse selection, live header) and the **classic** line-mode REPL (a
`while` loop in `Start-GenAIChat` driven by `Read-GenAILine`). The TUI has been the
default for some time and auto-falls-back to classic only when a real console is
unavailable. Carrying both means a **duplicated input dispatcher** (`#`/`!`/`/cmd`/gateway
routing exists once in each loop), classic-only helpers, a `-Classic` switch, a
deprecated `/classic` command, and a set of tests that exercise the dispatcher *through*
the classic loop. This removes the classic UI, leaving the TUI as the sole interactive
front-end and the headless `-Prompt` path as the scripted escape hatch.

## Goals

- Delete the classic line-mode REPL and its classic-only helpers.
- When the TUI cannot run (no real console, redirected/piped I/O, `POWERGENAI_NOCOLOR`,
  or `Enter-GenAITui` throws at startup), **hard-fail with a clear guidance message** —
  no silent degraded mode.
- Keep everything the TUI shares (line-editor reducer, editor state, vim reducer, the
  chat turn, prompt helper).
- Keep the headless `-Prompt` / `Invoke-GenAIHeadlessChat` path fully intact.
- Preserve the meaningful test coverage that previously rode on the classic loop by
  re-pointing it at the units that already exist and are independently testable.

## Non-goals

- Changing the TUI's behavior, rendering, or dispatch logic.
- Changing the headless path.
- Adding a new dispatch abstraction. The input dispatcher now has a single caller
  (the TUI loop); extracting a shared helper purely for testability is explicitly out
  of scope (YAGNI).
- Preserving `POWERGENAI_NOCOLOR` as a "plain interactive UI" mode. With classic gone,
  `NOCOLOR` is just another TUI-unsupported trigger (a deliberate, documented behavior
  change).

## Decisions (resolved in brainstorm)

1. **Hard-fail with guidance** when the TUI can't run — no fallback UI.
2. **`POWERGENAI_NOCOLOR` is treated as TUI-unsupported** (same hard-fail). `NOCOLOR`
   already makes `Test-GenAITuiSupported` return `$false`, so this needs no new branch.
3. **Test rework = re-point to existing testable units** (Option A): the stranded
   dispatcher tests move to `Invoke-GenAINativeCommand` (the `!`/session-cwd behavior)
   and direct registry / `Get-GenAISlashCommand` lookups for command routing. No new
   shared dispatch helper is extracted.

## Architecture

### Delete

- `Private/Read-GenAILine.ps1` — the classic line reader (classic-only; no other caller).
- `Private/Resolve-GenAILineContinuation.ps1` — backslash multi-line continuation
  (consumed only by the classic loop).
- `tests/Private.ResolveGenAILineContinuation.Tests.ps1` — tests for the above.

### Keep (shared with the TUI — do NOT touch)

- `Step-GenAILineEditor` (pure reducer), `Get-GenAIEditorState`, `Step-GenAIVimNormal`
  and the rest of the vim/visual reducers — the TUI's pinned input row uses them.
- `Get-GenAICommonPrefix` (Tab LCP), `Invoke-GenAIChatTurn`, `ConvertTo-GenAIStreamLine`,
  `Format-AIResponse`, `Read-GenAIPrompt`.
- `Invoke-GenAIHeadlessChat` and the `-Prompt` early-return.
- Tests: `tests/Private.StepGenAILineEditor.Tests.ps1`, `tests/Private.EditorState.Tests.ps1`.

### Modify — `Public/Start-GenAIChat.ps1`

- Remove the `-Classic` parameter and any reference to `$Classic`.
- Remove the classic `while ($true)` REPL loop (the input-dispatch block + its trailing
  `Save-GenAIActiveSession`).
- The interactive path becomes: headless early-return (unchanged) -> banner -> call
  `Invoke-GenAITuiLoop`. No branching on its return value.
- Replace the TUI-unsupported branch and the old TUI->classic fall-through with a single
  **hard-fail**: if `Test-GenAITuiSupported` returns `$false`, print the guidance block
  (below) and `return` without starting an interactive session.
- Keep `Test-GenAITuiSupported` as the single gate (it already returns `$false` for
  `POWERGENAI_NOCOLOR`, redirected I/O, and non-console hosts).
- Remove the deprecated `/classic` slash-command registration.

### Modify — `Private/Invoke-GenAITuiLoop.ps1`

- Remove the `/classic` dispatch (`if ($cmdName -eq 'classic') { return $false }`).
- Remove the `/classic line mode` mention from the in-TUI help/welcome text.
- `Enter-GenAITui` failure path: instead of returning `$false` (which previously triggered
  the classic fallback), print the same guidance block and return cleanly. The function no
  longer carries a "fall back to classic" boolean contract; the caller does not branch on
  its return.

### Guidance message (printed on hard-fail)

```
PowerGenAI's interactive UI needs a real console with VT support.
  - Run it in Windows Terminal or conhost (not a redirected/piped host, ISE, or a CI runner).
  - POWERGENAI_NOCOLOR disables the interactive UI - unset it to run interactively.
  - For scripted or one-shot use:  Start-GenAIChat -Prompt "<text>" [-OutputFormat text|markdown|json]
```

## Data flow

`Start-GenAIChat` (no `-Prompt`) -> banner -> `Test-GenAITuiSupported`?
  - `$false` -> print guidance -> `return`.
  - `$true`  -> `Invoke-GenAITuiLoop` (which, if `Enter-GenAITui` throws, prints the same
    guidance and returns).

`Start-GenAIChat -Prompt <text>` -> `Invoke-GenAIHeadlessChat` (unchanged).

## Error handling

- TUI unsupported (incl. `NOCOLOR`, redirected I/O) -> guidance + clean return, exit 0.
- `Enter-GenAITui` throws -> guidance + clean return (no stack trace dumped to the user).
- No new failure modes are introduced; the AI turn and session persistence inside the TUI
  loop are unchanged.

## Testing

- **Delete** `tests/Private.ResolveGenAILineContinuation.Tests.ps1`.
- **Rework `tests/Private.SessionDispatch.Tests.ps1`:** the substance is "`!` runs in the
  active session's working directory." Re-point it to call `Invoke-GenAINativeCommand`
  directly with a working directory (already independently testable), dropping the
  classic-loop / `Read-GenAILine` scaffolding.
- **Rework `tests/Public.StartGenAIChat.Tests.ps1`:**
  - Drop the `-Classic`-driven dispatcher-routing cases (the classic loop they exercised
    no longer exists).
  - Command-routing coverage moves to direct registry / `Get-GenAISlashCommand` lookups.
  - Add a case: when `Test-GenAITuiSupported` returns `$false` (mocked), `Start-GenAIChat`
    prints the guidance and does **not** enter an interactive loop (mock
    `Invoke-GenAITuiLoop` and assert it is never called).
  - Keep mocking the startup conversation-migration and any session IO so no real user
    data is touched.
- Full suite + lint after the change. Target: suite stays green (~875/0 today, minus the
  deleted continuation tests), lint 0 Errors. No new network/host access; tests mock
  externals.

## Governance (IL5)

No change to the no-execution / confirm / audit posture. The removed code is UI plumbing.
All surviving interactive code remains `Public/` + `Private/` (ships); deleted files leave
the deploy set smaller.

## Deploy boundary (IL5)

`Public/Start-GenAIChat.ps1` and `Private/Invoke-GenAITuiLoop.ps1` continue to ship.
`Private/Read-GenAILine.ps1` and `Private/Resolve-GenAILineContinuation.ps1` are removed
from the deploy set. Tests and docs are dev-only as always.

## Docs to update

- `CLAUDE.md` — remove `/classic` and the "auto-fallback to line mode" descriptions;
  note the TUI is the sole interactive UI with a hard-fail on unsupported hosts.
- `README.md` — remove classic / line-mode references (~23-24, 55-56, 100, 120-123, 135,
  271, 337-338).
- `docs/claude-code-parity.md:27` and `docs/slash-autocomplete-design.md:17` — drop the
  `/classic` references.

## Out of scope / future

- Extracting a shared input-dispatch helper (single caller; YAGNI).
- Any TUI feature change.
- Re-introducing a no-color interactive mode.
