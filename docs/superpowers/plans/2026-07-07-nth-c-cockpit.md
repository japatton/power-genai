# Interactive Task Cockpit Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** The task panel becomes interactive: Ctrl+T cycles mode→focus→blur; focused, Up/Down select a step, Enter runs the next actionable step, `s` skips / `r` resets the selected step — every action through the EXISTING gated `/task` command layer.

**Architecture:** A faithful MIRROR of the proven session-panel path (converter focused-nav → reducer cases + effects → loop effect dispatch). Spec: `docs/superpowers/specs/2026-07-07-nice-to-haves-design.md` § C. Survey with the session template + task-sidebar current code VERBATIM (READ FIRST, both tasks): `.git/sdd/nicetohave-survey.md` § C.

**Tech Stack:** PowerShell 7.6+, Pester 5, PSScriptAnalyzer.

## Global Constraints

- **No new execution:** every effect invokes the registered `task` command's action (the same gated `/task run` / `/task step skip|reset` a user types — prompts, terminal guards, audits all intact). The cockpit adds SPELLINGS, not capabilities.
- **The session panel is the template** — mirror its shapes exactly (the survey has each block verbatim): the converter's focused-nav-swallows-keys convention, the reducer's guarded case style, per-row `Inverse` selection rendering, the loop's effect-dispatch placement beside `SwitchSession`.
- **View-only degrade intact:** unfocused behavior (incl. auto-switch-on-run, live refresh) byte-identical; `Format-GenAITaskSidebar`'s new `-Selected -Focused` default to today's output when absent (all existing sidebar tests pass UNCHANGED).
- Selection is over the SNAPSHOT's `Steps` array (`Num` = 1-based display; effects send `Num`). Enter = run NEXT actionable (selection informational for run, exactly `/task run`). Pure ASCII. Foreground full suites. No `--no-verify`; no trailers.

---

## Task 1: Pure brain — converter, reducer, sidebar selection

**Files:** Modify `Private/Convert-GenAITuiEvent.ps1`, `Private/Update-GenAITuiState.ps1`, `Private/Format-GenAITaskSidebar.ps1`, `Private/Invoke-GenAITuiLoop.ps1` (state init only: `TaskPanel` gains `Selected = 0; Focused = $false`). Tests: extend `tests/Private.TuiEvents.Tests.ps1`, `tests/Private.TuiState.Tests.ps1`, `tests/Private.TuiTaskPanel.Tests.ps1`.

**Interfaces produced (Task 2 consumes):** reducer effects `@{ Type = 'TaskRun' }` and `@{ Type = 'TaskStep'; Verb = 'skip'|'reset'; Num = <1-based int> }`.

- [ ] **Step 1 (TDD, converter):** with the task panel focused (`State.TaskPanel.Focused`), keys map: Up/Down → `@{ Type = 'TaskPanelMove'; Dir = -1|1 }`; Enter → `TaskRunKey`; `s`/`S` → `TaskSkipKey`; `r`/`R` → `TaskResetKey`; Esc and Ctrl+T → `TaskPanelBlur`; EVERYTHING else swallowed (`None`) — mirror the session focused-nav block verbatim (placed with the same precedence: BEFORE the session block; note Ctrl+T's existing global mapping must now be ordered: task-focused Ctrl+T → blur; else if SidebarMode='task' and panel visible → `TaskPanelFocus`; else → the existing `ToggleTaskPanel`). Unfocused behavior unchanged (existing Ctrl+T/Ctrl+S tests green).
- [ ] **Step 2 (TDD, reducer):** cases mirroring the session ones: `TaskPanelFocus` (guard visible + SidebarMode task; `Focused=$true`; `Selected` defaults to the ACTIVE step's index in the snapshot Steps — first `Status -eq 'active'`, else first not-done/skipped, else 0); `TaskPanelBlur` (`Focused=$false`); `TaskPanelMove` (clamp over `@($State.TaskPanel.Task.Steps).Count`); `TaskRunKey` → blur + emit effect `TaskRun`; `TaskSkipKey`/`TaskResetKey` → blur + emit `@{ Type='TaskStep'; Verb='skip'|'reset'; Num = Steps[Selected].Num }` (no-op `None`-style when no task/steps). Effects returned exactly like `SessionActivate` returns `SwitchSession` (the survey shows the mechanism).
- [ ] **Step 3 (TDD, sidebar):** `Format-GenAITaskSidebar` gains `[int]$Selected = -1, [bool]$Focused = $false`: when `-Focused` and a step row's index equals `Selected`, that row's `Inverse = $true` (session mechanism); the overflow window, when focused, biases to keep the SELECTED step visible (reuse the existing centering math with Selected in place of the active index when focused). Defaults reproduce today's output byte-identically — ALL existing TaskSidebar/TaskPanel tests must pass UNCHANGED; add focused-selection + window-bias cases.
- [ ] **Step 4:** state init (`Selected`/`Focused` in the `TaskPanel` initializer). Foreground FULL suite (0 failed) + lint (0 errors).
- [ ] **Step 5: Commit** — `feat(tui): task-panel focus, step selection, and cockpit key mapping (pure brain)`

---

## Task 2: Loop effect dispatch + docs

**Files:** Modify `Private/Invoke-GenAITuiLoop.ps1`, `README.md`, `CLAUDE.md`.

- [ ] **Step 1:** beside the `SwitchSession` effect handler (survey shows it verbatim), handle the two new effects by invoking the registered `task` command UNCAPTURED exactly like the interactive-command path does (spinner treatment NOT needed — the task command manages its own): `TaskRun` → `& $script:GenAISlashCommands['task'].Action 'run'`; `TaskStep` → `... ('step ' + $effect.Verb + ' ' + $effect.Num)`; each wrapped in the same try/catch style as the interactive branch, followed by the existing post-`task` snapshot refresh + `forceRepaint` (reuse/mirror that block). The panel must be BLURRED before dispatch (the reducer already blurs — assert nothing here re-focuses). Terminal-task/no-task cases: the command layer's own guards print the refusal — no cockpit-side duplication.
- [ ] **Step 2:** source-inspection guard test (repo convention) asserting the loop dispatches both effects through `$script:GenAISlashCommands['task'].Action` (no direct pipeline calls — the gated-command-layer invariant).
- [ ] **Step 3:** docs — README task-panel paragraph gains the cockpit keys (`Ctrl+T focus · ↑/↓ select · Enter run · s skip · r reset · Esc back`); CLAUDE.md TUI bullet one dense phrase. No new commands/env vars.
- [ ] **Step 4:** foreground FULL suite (0 failed) + lint (0 errors).
- [ ] **Step 5: Commit** — `feat(tui): cockpit effects dispatch through the gated /task command layer`

---

## Self-Review (author checklist — completed)

**Spec coverage:** §C.1 focus model → T1 steps 1-2 (incl. the Ctrl+T three-state cycle); §C.2 state → T1 step 4; §C.3 render → T1 step 3; §C.4 dispatch → T2 step 1 (+the invariant guard test); §C.5 terminal guards inherited → T2 step 1 note. No gaps; nothing extra.

**Placeholder scan:** every step names exact effect shapes, key mappings, defaults, and the byte-identity bars; the survey carries the verbatim template code.

**Type consistency:** effect shapes defined in T1 = consumed in T2; `Num` 1-based from the snapshot (matches `/task step` semantics shipped in usability-B); `-Selected -1`/`-Focused $false` defaults preserve the view-only contract.
