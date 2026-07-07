# Deferred-Cleanup Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Execute the recorded deferred-cleanup list: the `Set-GenAITaskState` array-collapse root fix, the shared MRU-candidate helper, the DRY'd terminal refusal, sidebar switch-message parity, `/session show` render consistency, and three micro-doc/geometry tidies.

**Architecture:** Spec `docs/superpowers/specs/2026-07-07-deferred-cleanup-design.md` carries the per-item prescriptions (each originally written by a reviewer with file:line evidence). Two tasks: tasks-side refactors, sessions/TUI-side parity+polish. Behavior changes are limited to sidebar message parity and show's display normalization — everything else must be proven byte-identical by the existing suite.

**Tech Stack:** PowerShell 7.6+, Pester 5, PSScriptAnalyzer.

## Global Constraints

- **PowerShell 7.6+ only.** Pure refactors + presentation; **no execution/gates/new writes**. New/edited source pure ASCII beyond each file's existing `•` style.
- **Refactor discipline:** items 1-3 must leave every existing test green UNCHANGED (byte-identical messages/behavior) — a changed expectation there means the refactor drifted; STOP and report. Items 4-5 may add/update expectations only for the new parity/format contracts (document each).
- Helpers pure where specified; IO stays at the call sites. Locate all edits by content.
- Subagent commits omit the Co-Authored-By trailer. No `--no-verify`.

---

## Task 1: Tasks side (spec items 1-3)

**Files:** Modify `Private/Set-GenAITaskState.ps1`, `Public/Set-GenAITask.ps1`, `Private/Invoke-GenAITuiLoop.ps1`; create `Private/Get-GenAIResumeCandidateTask.ps1`. Tests: extend `tests/Private.TaskState.Tests.ps1` (or the file covering `Set-GenAITaskState`), create `tests/Private.ResumeCandidate.Tests.ps1`; update the nudge source-inspection test ONLY if it greps the inline pipeline.

- [ ] **Step 1 (item 1, TDD):** failing regression test — a 1-step task through `Set-GenAITaskState -Task $t -Now $now -Steps @(@{ Index = 0; Description = 'only'; Status = 'pending' })` returns a snapshot whose `Steps -is [array]` with `Count 1`; same for the no-`-Steps` path on a task holding one step. RED (current code collapses) → fix line 30 to `$newSteps = @(if ($PSBoundParameters.ContainsKey('Steps')) { $Steps } else { $Task.Steps })` → GREEN. Do NOT remove any call-site `@()` workaround.
- [ ] **Step 2 (item 2, TDD):** create `Private/Get-GenAIResumeCandidateTask.ps1` — CBH per house style; body: `return @(Get-GenAITaskList | Where-Object { -not (Test-GenAITaskTerminal -Task $_) }) | Select-Object -First 1`. Tests: MRU non-terminal picked (newest task terminal → skipped), all-terminal → `$null`, empty registry → `$null` (mock `Get-GenAITaskList`). Then repoint BOTH duplicate sites (the loop's nudge block; the resume fallback in `Set-GenAITask.ps1`) to the helper — existing behavior tests stay green; update the proximity source-inspection test's grep target if needed (it must now find the helper call).
- [ ] **Step 3 (item 3):** add file-local `Format-GenAITaskTerminalRefusal -Task` in `Set-GenAITask.ps1` returning the EXACT current refusal string (`"`n• Task '<name>' is <status> - /task resume to reopen it, or /task new.`n"`); replace all four inlined copies. Existing guard tests must pass UNCHANGED (byte-identity proof).
- [ ] **Step 4:** run the task/tui test files touched, then FULL suite (0 failed) + lint (0 errors).
- [ ] **Step 5: Commit** — `refactor(task): array-collapse root fix, shared MRU candidate, DRY terminal refusal`

---

## Task 2: Sessions/TUI side (spec items 4-6)

**Files:** Modify `Public/Set-GenAISession.ps1`, `Private/Invoke-GenAITuiLoop.ps1`, `Private/Start-GenAISpinner.ps1` (doc only), `README.md`; create `Private/Format-GenAISessionSwitchNotice.ps1`. Tests: create `tests/Private.SessionSwitchNotice.Tests.ps1`, extend `tests/Public.Session.Tests.ps1`.

- [ ] **Step 1 (item 4, TDD):** create `Format-GenAISessionSwitchNotice -Session <record>` (pure) returning an ARRAY of `@{ Text; Color }`: line 1 = the switched confirmation INCLUDING the settings delta exactly as `/session switch` prints today (` - model <m>, provider <p>` with the `stark` fallback, `, role <r>` when set); optional line 2 = the missing-dir warning (present only when `WorkingDir` doesn't exist). Tests: delta content, role optional, stark fallback, warn line presence/absence. Then: `/session switch` composes its output FROM the helper (Write-Host per pair — the resulting text byte-identical to today; its existing tests must stay green apart from any that assert the OLD pre-helper composition ordering — document), and the loop's `SwitchSession` effect renders the same pairs via `Add-GenAITuiLine` after its existing switch call (parity delivered). Update/extend the effect's coverage per the repo's source-inspection convention if direct testing isn't feasible.
- [ ] **Step 2 (item 5, TDD):** `/session show` — Created/LastUsed both render `yyyy-MM-dd HH:mm` (parse whatever the record holds: ISO string or [datetime]; normalize via `[datetime]::Parse(...,Invariant,RoundtripKind)` when string); LastUsed appends ` (<relative>)` via `Get-GenAIRelativeTime`; empty Model renders `(default)`. Exact-format tests (fixed fixture dates). The `stark`/provider display expression becomes ONE file-local helper used by `show` + the switch-notice composition (if the notice helper lives in another file, it owns its own copy — keep each pure; note which).
- [ ] **Step 3 (item 6):** `Start-GenAISpinner.ps1` `.EXAMPLE` → `-Row (Get-GenAITuiStatusRow -State $state)`; README resume-nudge phrasing softened (e.g. "the nudge's suggestion re-computes at command time"); `$edgeRow` in the loop → `([int](Get-GenAITuiBottomLayout -State $state).ViewH - 1)` for EdgeDown (and keep EdgeUp's value semantics identical — read the current block; the SP3 final review proved the clamp equivalence, your change must preserve exactly that outcome; run the selection/scroll test files after).
- [ ] **Step 4:** run session/tui files, FULL suite (0 failed) + lint (0 errors).
- [ ] **Step 5: Commit** — `polish(session,tui): sidebar switch parity, show render consistency, geometry/doc tidies`

---

## Self-Review (author checklist — completed)

**Spec coverage:** items 1-3 → Task 1 steps 1-3; items 4-6 → Task 2 steps 1-3. All six recorded items assigned; ship-as-is-twice items correctly excluded.

**Placeholder scan:** each step names exact code/format contracts or the byte-identity proof it must satisfy; the two "update the source-inspection test if needed" notes are conditional on a verifiable grep, not deferred work.

**Type consistency:** `Get-GenAIResumeCandidateTask` returns a task record or `$null` (both consumers null-check today); `Format-GenAISessionSwitchNotice` returns `@(@{ Text; Color })` consumed by Write-Host and Add-GenAITuiLine paths; `Format-GenAITaskTerminalRefusal -Task` matches `Test-GenAITaskTerminal -Task`'s shape.
