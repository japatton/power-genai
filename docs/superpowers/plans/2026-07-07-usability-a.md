# Usability Package A Implementation Plan (bugs + quick wins)

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Fix the picker data-loss bug, make `/session rm` confirm, guard terminal tasks, make switches communicate what changed, clarify `run <n>`, warn on missing dirs, unify verb lists, and scope the verify confirm per-task.

**Architecture:** Surgical dispatcher edits in `Public/Set-GenAISession.ps1`, `Public/Set-GenAITask.ps1`, and `Public/Start-GenAIChat.ps1` (picker branch), each with dispatch-style Pester coverage. The usability evidence files (`.git/sdd/usability-sessions.md`, `.git/sdd/usability-tasks.md`) carry the exact current code at every cited line — READ THEM FIRST; locate every edit by content, not line number.

**Tech Stack:** PowerShell 7.6+, Pester 5, PSScriptAnalyzer.

## Global Constraints

- **PowerShell 7.6+ only.** Edited lines pure ASCII except where the file's existing message style uses `•` — match the surrounding message style exactly (these files already carry the bullet; do not add OTHER non-ASCII).
- **No execution added; registry CRUD + messages only.** The apply/verify pipelines, gates ORDER, and audit records are untouched except where this plan explicitly adds audit-visible messaging or TIGHTENS gate 3's scope.
- Prompts via `Read-GenAIPrompt`; output via `Write-GenAIOutput` (the `/task` family) or the file's existing sink (`/session` uses `Write-Host` — keep each file's existing convention).
- Tests: Pester 5 `InModuleScope PowerGenAI`, mock `Read-GenAIPrompt`/`Write-GenAIOutput`/`Write-Host` per the existing dispatch-test style; registries under a temp `-Root`. Never touch the real `%APPDATA%`.
- Existing tests must stay green; only additive expectations may be added (document any changed one).
- Subagent task commits omit the Co-Authored-By trailer. No `--no-verify`.

---

## Task 1: Sessions side (A1 picker fix, A2 rm confirm, A4a switch delta, A6a missing-dir warn, A6b verb lists)

**Files:** Modify `Public/Start-GenAIChat.ps1` (picker "new" branch), `Public/Set-GenAISession.ps1`. Test: extend the session dispatch test file (`ls tests/ | grep -i session` — likely `tests/Public.Session.Tests.ps1`).

**Read first:** `.git/sdd/usability-sessions.md` — it excerpts the current code at every site below.

- [ ] **Step 1: Failing tests.** Add to the session test file (adapt fixtures to the file's existing harness — it already stubs the registry root and mocks output; match its style):

```powershell
    It 'picker-new collision loads the existing session instead of overwriting (A1)' {
        # Arrange an existing session record named 'proj'; drive the code path the picker "new" branch
        # uses with the SAME name; assert the existing record's Messages survive and the notice says
        # "already exists - resuming it". The exact entry point is the picker result handling in
        # Start-GenAIChat.ps1 - if that branch is not directly invokable, extract its new-session block
        # into a testable private helper (New-GenAISessionOrResume -Name -Path) and test THAT, with
        # Start-GenAIChat calling it (document the extraction).
    }
    It '/session rm asks for confirmation and deletes only on y (A2)' { }
    It '/session rm declined leaves the session intact and prints a cancel notice (A2)' { }
    It '/session switch confirmation includes the applied model and provider (A4a)' { }
    It '/session switch to a session whose WorkingDir is missing warns but still switches (A6a)' { }
```

Write REAL bodies for all five (the comments above describe intent — your tests must assert actual strings/registry state; the evidence file quotes the current messages to build on). Run → the new ones FAIL.

- [ ] **Step 2: Implement, in this order:**

**(A1)** In `Public/Start-GenAIChat.ps1`, the picker "new" branch (evidence file cites it at ~:119-123) currently builds `New-GenAISessionRecord` + `Save-GenAISession` unconditionally. Change: compute the safe name (`ConvertTo-GenAISessionSafeName`) and check the registry exactly as `/session new` does (evidence cites `Set-GenAISession.ps1:60`); when it exists, `Import-GenAISession` + apply it (the same load path the picker's RESUME branch uses) and emit `Session '<name>' already exists - resuming it.` via the picker's existing notice mechanism; only create when genuinely new. Prefer extracting the shared "create-or-resume by name" into a small private helper if the branch is untestable inline (note it in your report).

**(A2)** In `Public/Set-GenAISession.ps1`'s `'rm'` case: before the delete, `$ans = Read-GenAIPrompt -Prompt ("Delete session '" + $name + "' and its conversation? (y/N)")` → `if ($ans -notmatch '^(y|yes)$') { Write-Host "`n• Removal cancelled.`n" -ForegroundColor Yellow; return }`. Keep the existing delete + messages after the gate. (Mirror `/task rm`'s confirm — the evidence file quotes it.)

**(A4a)** In the `'switch'` case, append to the existing switch confirmation message: ` - model <Model>, provider <Provider>` (from the loaded record; append `, role <Role>` only when Role is non-empty). One line total, same color.

**(A6a)** Same case: after loading the record and before/with the confirmation, `if (-not (Test-Path -LiteralPath $record.WorkingDir)) { Write-Host ("`n• Working dir '" + $record.WorkingDir + "' is missing - ! and /run and /apply will fail there.`n") -ForegroundColor Yellow }` — switch still proceeds.

**(A6b)** Unify the three `/session` verb lists (registration `-Description`, the bare-list footer line, the usage/default line — evidence cites all three) to ONE canonical set: `list|new|switch|rename|rm|pin|unpin|panel` (plus `show` arrives in Package B — do NOT add it now).

- [ ] **Step 3: Run the session test file → all green; then the full suite + lint** (`./build.ps1 -Task Test` → 0 failed; `-Task Lint` → 0 errors).

- [ ] **Step 4: Commit**

```bash
git add Public/Start-GenAIChat.ps1 Public/Set-GenAISession.ps1 tests/<session test file> <any helper file>
git commit -m "fix(session): picker collision resumes instead of overwriting; rm confirms; switch says what changed"
```

---

## Task 2: Tasks side (A3 terminal guards, A4b auto-pause message, A5 run <n> wording, A6c per-task verify confirm)

**Files:** Modify `Public/Set-GenAITask.ps1` (+ `Private/Suspend-GenAIOtherActiveTask.ps1` ONLY if it must return the paused names — check first; prefer reading its return/current shape). Test: extend the task dispatch tests (`tests/Public.TaskDispatch.Tests.ps1` + the verify tests `tests/Public.TaskVerify.Tests.ps1`).

**Read first:** `.git/sdd/usability-tasks.md` — exact current code for every site.

- [ ] **Step 1: Failing tests** (real bodies, existing harness style):

```powershell
    It '/task run refuses on a done task with the reopen hint (A3)' { }
    It '/task plan and /task pause refuse on an abandoned task (A3)' { }
    It '/task switch to a done task appends the view-only note (A3)' { }
    It 'activating a task prints the auto-paused name when another was active (A4b)' { }
    It '/task usage text describes run <n> as a step count (A5)' { }
    It 'the typed verify confirm applies per task, not per session (A6c)' { }
```

Run → FAIL (except any that accidentally pass — investigate those before proceeding).

- [ ] **Step 2: Implement:**

**(A3)** Add one small private-in-file helper near the dispatcher's other helpers:

```powershell
function Test-GenAITaskTerminal {
    param($Task)
    return ($Task -and ([string]$Task.Status -in @('done', 'abandoned')))
}
```

At the TOP of the `run`(+`run all`)/`plan`/`pause` handlers and the `verify run` path (after the no-active-task check), insert:

```powershell
            if (Test-GenAITaskTerminal -Task $script:genAITaskActive) {
                Write-GenAIOutput -Text ("`n• Task '" + [string]$script:genAITaskActive.Name + "' is " + [string]$script:genAITaskActive.Status + " - /task resume to reopen it, or /task new.`n") -Color 'Yellow'
                return
            }
```

(`resume`/`done`/`abandon`/`rm`/`show`/`switch`/`list`/`panel`/`verify enable|disable` are NOT guarded — resume is the reopen lever; the rest are safe.) In `Switch-GenAITaskTo`'s terminal-select path (or the switch handler's message), append ` (view-only - /task resume to reopen)` to the confirmation for done/abandoned targets.

**(A4b)** Read `Private/Suspend-GenAIOtherActiveTask.ps1`: if it already returns the paused task name(s), use them; otherwise make it return them (additive — callers that ignore output are unaffected). At the three activation sites (`new`, `switch`-to-non-terminal, `resume`), when a name came back, append/emit `(auto-paused '<name>')` alongside the existing activation message, same color, via `Write-GenAIOutput`.

**(A5)** Update every usage/help string + the CBH that mentions `run` so `<n>` reads as a count, e.g. `run [all|<n>]  - apply the next step, all remaining, or up to <n> steps`. No behavior change.

**(A6c)** Replace the session-wide flag (evidence cites `Set-GenAITask.ps1:524-529`):

```powershell
    if (-not $script:genAIVerifyConfirmed) {
        ...
        $script:genAIVerifyConfirmed = $true
```

with a per-task set:

```powershell
    if (-not $script:genAIVerifyConfirmedTasks) { $script:genAIVerifyConfirmedTasks = @{} }
    $taskKey = [string]$active.Name
    if (-not $script:genAIVerifyConfirmedTasks[$taskKey]) {
        ...same typed-'run' prompt + decline path...
        $script:genAIVerifyConfirmedTasks[$taskKey] = $true
```

(match the surrounding variable names — the evidence file has the exact block; keep the prompt text and decline behavior identical, only the SCOPE changes). Grep for any other `genAIVerifyConfirmed` reference and migrate it.

- [ ] **Step 3: Run the task dispatch + verify test files → green (document any additive expectation changes); then full suite + lint → 0 failed / 0 errors.**

- [ ] **Step 4: CLAUDE.md** — two phrase-level updates: the Tasks bullet's "per-session typed `run` confirm" → "per-task typed `run` confirm"; add "terminal (done/abandoned) tasks are view-only until `/task resume`".

- [ ] **Step 5: Commit**

```bash
git add Public/Set-GenAITask.ps1 Private/Suspend-GenAIOtherActiveTask.ps1 CLAUDE.md tests/<touched test files>
git commit -m "feat(task): terminal-task guards, visible auto-pause, per-task verify confirm, run <n> wording"
```

---

## Self-Review (author checklist — completed)

**Spec coverage:** A1→T1(A1), A2→T1(A2), A3→T2(A3), A4→T1(A4a)+T2(A4b), A5→T2(A5), A6→T1(A6a,A6b)+T2(A6c). All Package A items assigned; Package B explicitly excluded (verb list note).

**Placeholder scan:** the Step-1 test stubs are intent descriptions with an explicit instruction to write real bodies against the evidence file's quoted messages — the implementers own TDD here because the exact current strings live in the evidence files, which are mandatory reading. All implementation snippets are concrete.

**Type consistency:** `Test-GenAITaskTerminal -Task` used at every guard; `$script:genAIVerifyConfirmedTasks` hashtable keyed by task Name everywhere; `Suspend-GenAIOtherActiveTask` return additive.
