# Usability Package B Implementation Plan (affordances)

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** `/session show` + a richer list (preview before switching), `/task edit` + `/task step` (post-creation control), a startup task-resume nudge, and in-app hotkey discoverability — plus the deferred Package A cosmetics and the stale-verify-confirm-on-rm cleanup.

**Architecture:** Subcommand additions inside the two existing dispatchers (`Public/Set-GenAISession.ps1`, `Public/Set-GenAITask.ps1`), one pure nudge formatter, and two thin loop lines. Spec: `docs/superpowers/specs/2026-07-07-usability-hardening-design.md` (§ Package B). Evidence files (`.git/sdd/usability-sessions.md` / `usability-tasks.md`) carry current-code excerpts — READ FIRST; locate edits by content.

**Tech Stack:** PowerShell 7.6+, Pester 5, PSScriptAnalyzer.

## Global Constraints

- **PowerShell 7.6+ only.** Registry CRUD + presentation; **no execution added** — `/task edit verify` only STORES a human-typed command (and REVOKES that task's per-task typed-`run` confirm); `/task step` mutates step records only. Gate order untouched.
- Terminal-task guard (`Test-GenAITaskTerminal`, from Package A) applies to `edit` and `step` too.
- Step `<n>` is 1-based in all user-facing text (the display convention), mapped to the stored 0-based `Index`; `step rm` renumbers remaining indexes densely.
- All task mutations audited via the existing `Add-GenAITaskAuditRecord` pattern (`edit-goal`/`edit-verify`/`step-added`/`step-removed`/`step-edited`).
- Match each file's message conventions (`Write-GenAIOutput` for `/task`, `Write-Host` for `/session`, existing `•` style; no OTHER non-ASCII). Tests in the existing harness style, temp roots only.
- **Keep the README current:** `/session` and `/task` rows + their sections gain the new subcommands in the same branch.
- Subagent commits omit the Co-Authored-By trailer. No `--no-verify`.

---

## Task 1: Sessions — `/session show`, richer list, deferred cosmetics

**Files:** Modify `Public/Set-GenAISession.ps1`. Test: extend `tests/Public.Session.Tests.ps1`.

- [ ] **Step 1: Failing tests** (real bodies in the file's existing harness):
- `/session show <name>` prints Name, WorkingDir (with a ` [missing]` marker when the dir doesn't exist), Model, Provider (empty renders as `stark`), Role (omitted when empty), Pinned, Created, LastUsed, and the message count.
- bare `/session show` shows the ACTIVE session; unknown name → the file's standard not-found error style.
- `/session list` rows now include the model and a relative last-used (reuse the picker's relative-time helper if one exists — check `Format-GenAISessionPicker`/`Show-GenAISessionPicker`; if the logic is inline there, extract or replicate minimally and note it).
- The A-deferred cosmetics: switch delta renders empty Provider as `stark`; the `(dir). - model` seam becomes ` (dir) - model ...` or equivalent single clean separator (pick one, assert it); CBH `.DESCRIPTION` verb list includes `panel` and `show`.

- [ ] **Step 2: Implement.** Add the `'show'` case to the dispatcher switch (near `list`); enrich the `list` row format; apply the three cosmetics; add `show` to ALL the verb surfaces Package A unified (footer line, usage line, registration `-Description`, CBH) — keep them byte-identical to each other.

- [ ] **Step 3: Session tests green → full suite (0 failed) + lint (0 errors).**

- [ ] **Step 4: README** — `/session` command-reference row gains `show`; the Sessions section gets one line ("preview a session with `/session show` before switching; `list` shows model + last-used").

- [ ] **Step 5: Commit** — `feat(session): /session show + richer list (preview before you switch)`

---

## Task 2: Tasks — `/task edit` + `/task step`, startup nudge, hotkey hint

**Files:** Modify `Public/Set-GenAITask.ps1`, `Private/Invoke-GenAITuiLoop.ps1`; create `Private/Format-GenAITaskResumeNudge.ps1`. Test: extend `tests/Public.TaskDispatch.Tests.ps1`; create `tests/Private.TaskResumeNudge.Tests.ps1`.

- [ ] **Step 1: Failing tests** (real bodies):
- `/task edit goal <text>` updates the active task's Goal, saves, audits `edit-goal`, confirms with the new goal; bare `/task edit` prints usage; `edit` on a terminal task refuses (Package A guard).
- `/task edit verify <command>` updates VerifyCommand, audits `edit-verify`, REVOKES `$script:genAIVerifyConfirmedTasks[<name>]`, and says so (`verify confirm reset - /task verify will re-confirm`).
- `/task rm` (confirmed) ALSO revokes that task's entry in `$script:genAIVerifyConfirmedTasks` (the Package A final-review fold-in).
- `/task step add <desc>` appends a `pending` step with the next dense Index, audits `step-added`.
- `/task step rm <n>` (y/N confirm) removes 1-based step n, renumbers remaining Indexes densely (assert Index sequence 0..k-1 after removal), audits `step-removed`; out-of-range n → clear error.
- `/task step skip <n>` / `done <n>` / `reset <n>` set Status skipped/done/pending respectively (reset from any of failed|skipped|done), audit `step-edited`; each confirms with the step's 1-based number + description.
- `Format-GenAITaskResumeNudge -Name -Done -Total -Status` → `Task '<name>' (<done>/<total> done, <status>) - /task resume to continue.` (pure, exact string).
- The `/help` header includes the hotkey hint line.

- [ ] **Step 2: Implement.**
- `edit` + `step` subcommand cases in the dispatcher (terminal guard first, then the no-active-task check pattern the file already uses; reuse `Set-GenAITaskState`/`Save-GenAITask`/`Add-GenAITaskAuditRecord` + `$script:genAITaskActive` reassignment exactly like the neighboring mutating cases — the evidence file and the existing `done`/`abandon` handlers are the model).
- The rm-revoke line in the existing `'rm'` confirmed path.
- `Private/Format-GenAITaskResumeNudge.ps1` (pure). Startup nudge: in `Invoke-GenAITuiLoop.ps1`, immediately AFTER the first-run welcome block, add: read `Get-GenAITaskList`, pick the most-recently-used NON-terminal task (Status not done/abandoned), and if found `Add-GenAITuiLine` the nudge with role `notice-dim`. NO activation — purely informational.
- Hotkey hint: in the `/help` handler, after the existing `'  /help ?   /exit /quit   !<cmd> native'` line, add `Add-GenAITuiLine -State $state -Text '  Ctrl+S session sidebar   Ctrl+T task panel' -Color 'notice-dim'`.
- Registration `-Description`, CBH, and the usage/default lines gain `edit` and `step` (keep every verb surface in agreement).

- [ ] **Step 3: Task tests + nudge tests green → full suite (0 failed) + lint (0 errors).**

- [ ] **Step 4: README + CLAUDE.md** — `/task` row gains `edit|step`; Tasks section: two lines (edit goal/verify with the confirm-revoke note; step add/rm/skip/done/reset with 1-based numbering); the startup nudge mentioned beside the session-resume sentence. CLAUDE.md Tasks bullet: one dense phrase for edit/step + the nudge.

- [ ] **Step 5: Commit** — `feat(task): /task edit + /task step, startup resume nudge, hotkey discoverability`

---

## Self-Review (author checklist — completed)

**Spec coverage:** B1→Task 1; B2 (edit/step + revoke + rm-revoke fold-in)→Task 2; B3 (nudge, no activation)→Task 2; B4 (hotkey hint)→Task 2; A-deferred cosmetics→Task 1. Governance: only human-typed strings stored; revoke TIGHTENS gate 3; step CRUD is store-only.

**Placeholder scan:** Step-1 entries name exact behaviors + exact strings where they are contracts (nudge formatter, revoke message); implementers own test bodies against the evidence files' quoted current code — the pattern used successfully in Package A.

**Type consistency:** `Test-GenAITaskTerminal` (Package A) reused; `$script:genAIVerifyConfirmedTasks` keyed by Name (Package A shape); step Index stays 0-based in storage / 1-based in display per the established convention; `Format-GenAITaskResumeNudge` params match the snapshot fields (Done/Total from `Get-GenAITuiTaskSnapshot`'s counting rules — done+skipped).
