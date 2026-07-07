# Interrupt-a-Streaming-Turn Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Esc stops a streaming reply — partial kept (with an honest history marker), type-ahead preserved, buffered fallback NOT falsely triggered, and an `esc stops` hint that only shows when true.

**Architecture:** Cooperative cancellation, sentinel-based. Spec: `docs/superpowers/specs/2026-07-07-interrupt-streaming-design.md`. Survey with VERBATIM current code for every seam (READ FIRST, all tasks): `.git/sdd/interrupt-survey.md`. Three tasks: (1) poll + type-ahead infra, (2) transport aborts, (3) turn plumbing + hint + docs.

**Tech Stack:** PowerShell 7.6+, Pester 5, PSScriptAnalyzer.

## Global Constraints

- **PowerShell 7.6+ only.** Pure ASCII additions (the notice's `✻` via `[char]0x273B` if used; check each file's conventions).
- **Interrupt is DATA, never an exception** — the two survey-proven traps are binding: (a) `Invoke-GenAIChatTurn`'s stream `catch` re-issues the turn buffered on ANY throw — an interrupted result must return through the normal path; (b) `Invoke-GenAIClaudeTurn` retries with full history on non-zero exit — the `Interrupted` flag bypasses both the throw and the retry.
- **Default behavior byte-identical:** with `-ShouldStop` unset/`$null` and no Esc pressed, every existing test must pass UNCHANGED (any expectation change = drift; STOP and report).
- **History discipline:** non-empty partial → commit `user` + `assistant`(partial + `` `n[reply interrupted by user]``); empty partial → commit NOTHING (survey: commits are success-only today; keep that shape).
- **The hint never lies:** `-Hint 'esc stops'` ONLY at the two chat-turn spinner starts, ONLY when `$script:genAIStreamEnabled` and the provider actually streams. The 34→44 width-cap change is UNIFORM at every start/stop site (grep-verify none left at 34; a mismatch = the SP2 blanking bug class).
- Run full suites in the FOREGROUND and wait (stall avoidance). No `--no-verify`; commits omit trailers.

---

## Task 1: `Test-GenAITuiInterrupt` + PendingEvents (type-ahead preservation)

**Files:** Create `Private/Test-GenAITuiInterrupt.ps1`, `tests/Private.TuiInterrupt.Tests.ps1`. Modify `Private/Invoke-GenAITuiLoop.ps1` (state init + event pump).

**Interfaces produced:** `Test-GenAITuiInterrupt` → `[bool]` (drains the native poll; queues non-Esc events onto `$script:genAITuiState.PendingEvents`; `$true` on Esc KeyDown vk27; `$false` when TUI inactive — zero reads). `State.PendingEvents` = `[System.Collections.Generic.Queue[object]]`.

- [ ] **Step 1 (TDD):** failing tests, mocked `Read-GenAITuiEvent` (it is a module function defined in `Initialize-GenAITuiInput.ps1` — mock InModuleScope; drive sequences via a script-scoped queue in the mock):
  - `[keyA, Esc]` → returns `$true`, PendingEvents has exactly keyA;
  - `[mouse, keyB, $null]` → `$false`, PendingEvents has both in order;
  - Esc first → `$true`, PendingEvents empty;
  - `$script:genAITuiState = $null` → `$false` and the reader mock invoked 0 times;
  - Esc requires `KeyDown` (a vk27 with `KeyDown=$false` is re-queued, not a trigger).
  Match the raw-event field names the real reader emits (survey Q4 excerpts: `Kind='Key'; KeyDown; VirtualKey; Ctrl; ...`).
- [ ] **Step 2:** implement `Test-GenAITuiInterrupt` (house CBH; lazily create `PendingEvents` if absent). Then in `Invoke-GenAITuiLoop.ps1`: add `PendingEvents = [System.Collections.Generic.Queue[object]]::new()` to the state init, and in the event pump replace the single read with: `$ev = if ($state.PendingEvents -and $state.PendingEvents.Count -gt 0) { $state.PendingEvents.Dequeue() } else { Read-GenAITuiEvent -TimeoutMs 100 }` (locate by content — survey Q5 cites the pump line).
- [ ] **Step 3:** tests green → foreground FULL suite (0 failed) + lint (0 errors).
- [ ] **Step 4: Commit** — `feat(tui): Esc-interrupt poll with type-ahead-preserving event requeue`

---

## Task 2: Transport aborts (HTTP SSE + claude stream process)

**Files:** Modify `Private/Invoke-GenAIStreamCall.ps1`, `Private/Invoke-GenAIClaudeStreamProcess.ps1`. Tests: existing stream tests must pass UNCHANGED (the default-null path); add result-shape tests where the seam is mockable.

**Interfaces produced:** `Invoke-GenAIStreamCall -ShouldStop <scriptblock=$null>` — result gains `Interrupted = [bool]` (present/false on normal completion). `Invoke-GenAIClaudeStreamProcess` result gains `Interrupted = [bool]`; `$proc` killable.

- [ ] **Step 1:** read the survey's Q1/Q3 verbatim loops. In `Invoke-GenAIStreamCall`: replace the blocking `$reader.ReadLine()` with the poll pattern —

```powershell
        $lineTask = $reader.ReadLineAsync()
        while (-not $lineTask.Wait(100)) {
            if ($ShouldStop -and (& $ShouldStop)) {
                $interrupted = $true
                try { $request.Abort() } catch { Write-Verbose 'stream abort' }
                break
            }
        }
        if ($interrupted) { break }   # outer read loop
        $line = $lineTask.Result
```

  (match the actual variable names from the survey excerpt — `$request` may be named differently; a faulted `$lineTask` after Abort must be swallowed, e.g. guard `$lineTask.Wait` in try/catch on the post-abort pass). Set `Interrupted` in the function's result/return contract (read the current contract in the excerpt; extend, don't reshape). The `finally` cleanup stays.
- [ ] **Step 2:** `Invoke-GenAIClaudeStreamProcess`: hoist `$proc` above the read loop (survey: currently function-local at `:41` and unreachable); same ReadLineAsync/Wait poll on `StandardOutput`; on stop → `$interrupted = $true; try { $proc.Kill($true) } catch {}`; the normalized result gains `Interrupted`; when `Interrupted`, the non-zero exit of the killed process must NOT set the error shape (IsError stays `$false`; FullText = the accumulated partial).
- [ ] **Step 3:** run every existing stream/claude-stream test file (`grep -l "StreamCall\|ClaudeStreamProcess\|StreamChunk" tests/*.ps1`) — ALL must pass unchanged (default-path byte-identity). Add: a `-ShouldStop`-fires unit if the seam is mockable without a live socket (if not honestly mockable, say so in the report — the transport loop is the CI-untested layer; the flag contract gets covered in Task 3's mocked turn tests). Foreground FULL suite + lint.
- [ ] **Step 4: Commit** — `feat(stream): cooperative -ShouldStop cancellation in both streaming transports`

---

## Task 3: Turn plumbing + esc hint + docs

**Files:** Modify `Private/Invoke-GenAIChatTurn.ps1`, `Private/Invoke-GenAIClaudeTurn.ps1`, `Private/Invoke-GenAITuiLoop.ps1`, `Private/Start-GenAISpinner.ps1` (+ its stop), the spinner call sites (cap change), `README.md`, `CLAUDE.md`. Tests: extend the ChatTurn/ClaudeTurn test files.

- [ ] **Step 1 (TDD — the real seam):** failing tests with mocked transports (InModuleScope, existing harness style):
  - ChatTurn + mocked `Invoke-GenAIStreamCall` returning `Interrupted=$true` with partial text → history = `user` + `assistant` ending in `[reply interrupted by user]`; `Invoke-GenAIRestCall`/buffered NOT invoked (`-Times 0 -Exactly`); returns the partial; `$script:genAILastTurnInterrupted -eq $true`.
  - Interrupted with EMPTY partial → history count unchanged; returns `$null`; flag still `$true`.
  - A non-interrupted stream THROW still falls back buffered (regression — the existing behavior).
  - ClaudeTurn + mocked stream-process result `Interrupted=$true, ExitCode=1, FullText='part'` → NO retry invocation, no throw, history/marker semantics, flag set.
  - Flag resets at turn start (two sequential turns: interrupted then normal → flag `$false` after the second).
- [ ] **Step 2:** implement per the spec: ChatTurn passes `-ShouldStop { Test-GenAITuiInterrupt }` only when `$script:genAITuiState` exists; handle the Interrupted result BEFORE the catch-fallback logic (in-band); flush partial via the existing `-Flush`; commit/skip per the history discipline; set/reset `$script:genAILastTurnInterrupted`. ClaudeTurn: thread `Interrupted` through its runProc normalization; bypass throw+retry when set. Loop: after each turn branch, when the flag is set append the dim notice (`[char]0x273B + ' Interrupted - partial reply kept'` / `... ' Interrupted'` when null returned), role `notice-dim`.
- [ ] **Step 3 (hint):** `Start-GenAISpinner -Hint ''` param — job text becomes `<frame> <verb>... (<N>s)` + `(' - ' + $Hint)` when Hint non-empty (still truncate-then-pad to MaxLen). Cap 34→44 at EVERY `-MaxLen`/`-Len` site (grep `Min(34` — expect ~13+ sites incl. `Read-GenAIPrompt`; replace uniformly with `Min(44`; then grep-verify zero `Min(34` remain in spinner expressions). Pass `-Hint 'esc stops'` ONLY at the two chat-turn starts (plain-chat + Prompt-command branches), gated: `$hint = if ($script:genAIStreamEnabled -and (Test-GenAITuiInterruptableProvider)) { 'esc stops' } else { '' }` — implement the tiny gate inline or as a one-liner helper reading the provider Kind (http or cli both stream; buffered-only contexts get `''` — simplest honest gate: `$script:genAIStreamEnabled` alone, since both provider kinds stream when it is on; document the choice).
- [ ] **Step 4:** run ChatTurn/ClaudeTurn/spinner/loop test files; foreground FULL suite (0 failed) + lint (0 errors).
- [ ] **Step 5 (docs):** README: the TUI section gains one line (Esc stops a streaming reply, partial kept; buffered turns not interruptible) + remove/adjust any stale "cannot interrupt" phrasing; CLAUDE.md TUI bullet: one dense phrase (Esc interrupt via `Test-GenAITuiInterrupt` poll + `-ShouldStop` transports + sentinel plumbing; hint shows only when true). The parity doc `docs/claude-code-parity.md` line about interrupt being deferred: mark it shipped (streaming turns).
- [ ] **Step 6: Commit** — `feat(chat): Esc interrupts a streaming reply - partial kept, honest hint, no false fallback`

---

## Self-Review (author checklist — completed)

**Spec coverage:** §1→T1; §2→T2; §3+§4→T3; failure semantics (stall responsiveness = the 100ms Wait; real-fault fallback regression test; PendingEvents replay) → T1/T2/T3 tests; governance/docs → T3. No gaps.

**Placeholder scan:** T2's transport edits cite the survey's verbatim loops and name the exact poll pattern with an explicit match-the-real-names instruction; the honest-mockability escape hatch is a report-it condition, not deferral. All other steps carry exact contracts/strings.

**Type consistency:** `Interrupted` flag name identical across both transport results and both turn consumers; `PendingEvents` Queue shape matches the pump's Dequeue; `-ShouldStop` scriptblock nullable default preserves byte-identity; `-Hint` default `''` preserves the SP2 job contract; `$script:genAILastTurnInterrupted` set in turns, read+reset in the loop/turn-start as specified in T3 Step 1's reset test.
