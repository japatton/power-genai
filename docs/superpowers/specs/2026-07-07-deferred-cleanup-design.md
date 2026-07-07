# Deferred-cleanup pass — Design

**Date:** 2026-07-07
**Status:** Approved (user: "work on the deferred-cleanup list"). Every item below was root-caused and
prescribed by a prior review (usability A/B finals, CC-polish SP3 final); this pass executes them.
Branch: `chore/deferred-cleanup`. Fable 5 orchestrates; Opus 4.8 implements.

## Items (tasks side)

1. **`Set-GenAITaskState` single-element-collapse ROOT FIX** (`Private/Set-GenAITaskState.ps1:30`):
   `$newSteps = if (...) { @($Steps) } else { @($Task.Steps) }` — the `if` expression's output unrolls a
   1-element array to a scalar. Fix: wrap the WHOLE expression — `$newSteps = @(if (...) { $Steps } else
   { $Task.Steps })` — with a regression test (1-step task → snapshot `Steps` is an array of count 1,
   `-is [array]`). The existing call-site workarounds (defensive `@()` wraps, direct `$snap.Steps`
   assignments) STAY — belt and suspenders.
2. **Shared MRU-candidate helper:** the "most-recently-used non-terminal task" pipeline is duplicated
   (`Invoke-GenAITuiLoop.ps1` nudge site; `Set-GenAITask.ps1` resume fallback) and inlines the terminal
   set that `Test-GenAITaskTerminal` centralizes. Extract pure `Get-GenAIResumeCandidateTask` (reads
   `Get-GenAITaskList`, filters via `Test-GenAITaskTerminal`, returns the first or `$null`); both sites
   consume it. Update the proximity-based source-inspection test if it greps the inline pipeline.
3. **DRY the terminal-refusal message** (inlined 4x in `Set-GenAITask.ps1`): one file-local
   `Format-GenAITaskTerminalRefusal -Task` returning the exact current string; all four guards use it
   (message byte-identical — existing tests must pass unchanged).

## Items (sessions/TUI side)

4. **Sidebar Enter-to-switch messaging parity:** the loop's `SwitchSession` effect prints only
   `• Switched to session '<name>'.` — it never gets A4a (settings delta) or A6a (missing-dir warn).
   Extract the composition from `/session switch` into a helper returning the notice line(s) (e.g.
   `Format-GenAISessionSwitchNotice -Session` → the switched line WITH ` - model <m>, provider <p>[,
   role <r>]`, plus an optional missing-dir warning line); `/session switch` and the loop effect both
   consume it (loop renders via `Add-GenAITuiLine`, command via `Write-Host` — the helper returns
   text+color pairs, not IO).
5. **`/session show` render consistency:** Created/LastUsed normalize to ONE fixed format
   (`yyyy-MM-dd HH:mm`, local) regardless of in-memory-ISO vs imported-[datetime]; LastUsed additionally
   appends the relative form (`(2h ago)` via `Get-GenAIRelativeTime`). Empty Model renders `(default)`
   (matching `list`). The `stark` empty-provider fallback moves to one file-local expression used by
   `show` + the switch notice.
6. **Micro-docs:** `Start-GenAISpinner` `.EXAMPLE` still shows `-Row ($state.Height - 1)` — update to
   the `Get-GenAITuiStatusRow` convention. README's resume-nudge "always works" phrasing softened to
   match actual semantics (re-computed at command time). `$edgeRow` in `Invoke-GenAITuiLoop.ps1` routes
   through `Get-GenAITuiBottomLayout` (proven behavior-identical by the SP3 final review — the clamp
   yields `viewH-1` either way; this completes the single-geometry-source goal).

## Non-goals

No behavior changes beyond item 4's message parity (additive lines on the sidebar path) and item 5's
display normalization. No new commands/env vars. Items triaged ship-as-is twice (announce
singularization, ragged list rows, banker's rounding) stay untouched — this pass is the RECORDED
deferred list only.

## Testing

Item 1 regression test (array preservation); item 2 helper tests (picks MRU non-terminal, skips
terminal, empty → $null) + both consumers still green; item 3 byte-identical messages (existing tests
prove it); item 4 helper tests (delta line, role optional, missing-dir line present/absent) + the
sidebar effect's source-inspection guard updated; item 5 exact-format tests. Full suite + lint 0
Error-severity.

## Governance (IL5)

Pure refactors + presentation. No execution, no gates, no writes beyond existing registry CRUD.
