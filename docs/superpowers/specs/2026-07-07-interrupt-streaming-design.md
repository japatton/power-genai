# Interrupt a streaming turn (Esc) — Design

**Date:** 2026-07-07
**Status:** Approved (user: "Go" on the last headline polish item). Grounded in
`.git/sdd/interrupt-survey.md` (verbatim excerpts of every seam). Branch `feature/interrupt-streaming`.
Fable 5 orchestrates; Opus 4.8 implements.

## Problem

A streaming reply cannot be stopped: the TUI's event pump and the turn share one thread, and the turn
blocks inside synchronous `ReadLine()` calls (HTTP SSE via `HttpWebRequest`; the claude CLI's stdout).
Pressing Esc today does nothing until the turn ends (events queue). Claude Code's `esc to interrupt`
is the single biggest interaction-parity gap left.

## Approach — cooperative cancellation, sentinel-based (no async rewrite)

Poll for Esc **between stream reads** using the TUI's own native event reader (safe to call from any
point on the main thread; `-TimeoutMs 0` is a non-blocking poll). Interrupt flows through the return
path as **data** (`Interrupted` flags), never as an exception — because the survey proved two
exception-shaped traps: (a) `Invoke-GenAIChatTurn`'s stream `catch` re-issues the whole turn BUFFERED
on any throw (an Esc-throw would silently restart the turn), and (b) a killed claude process exits
non-zero, which would fire the stale-session retry with full history. Both must be bypassed by the
flag, in-band.

**Scope:** streaming chat turns only — http SSE (stark/ollama/openwebui) and the claude stream-json
process. Buffered turns (`/stream` off, buffered fallback, `/apply`//`/buildfeature` generation) and
headless are NOT interruptible (the esc hint only shows when the turn is actually interruptible, so
the UI never lies). Esc behavior outside turns is unchanged (it is currently unmapped at the top level
— free).

## Components

### 1. Poll + type-ahead preservation (pure-ish, tested)

- **`Test-GenAITuiInterrupt`** (Private): when `$script:genAITuiState` exists, drain
  `Read-GenAITuiEvent -TimeoutMs 0` until empty or Esc: a Key event with `VirtualKey 27` + `KeyDown`
  → return `$true` immediately (remaining OS-queued events untouched); every OTHER event read is
  enqueued to `$State.PendingEvents` so **type-ahead survives** (today, keys typed during a turn queue
  in the OS buffer and land in the editor afterward — polling must not eat them). TUI inactive →
  `$false`, zero reads. Testable with a mocked `Read-GenAITuiEvent`.
- **`State.PendingEvents`** (`Queue[object]`, loop init): the event pump dequeues from it BEFORE
  calling the native reader, so re-queued events replay in order after the turn.

### 2. Transport aborts (the survey has each loop verbatim)

- **`Invoke-GenAIStreamCall`** gains `-ShouldStop <scriptblock>` (default `$null` = today's behavior,
  byte-identical). The blocking `$reader.ReadLine()` becomes `$task = $reader.ReadLineAsync()` +
  `while (-not $task.Wait(100)) { if ($ShouldStop -and (& $ShouldStop)) { <abort> } }`. Abort =
  `$request.Abort()` + swallow the faulted task, set `Interrupted` in the result, return what
  accumulated. Cleanup stays in the existing `finally`.
- **`Invoke-GenAIClaudeStreamProcess`**: hoist the function-local `$proc` so it is killable; same
  ReadLineAsync/Wait poll around the stdout read; on stop → `$proc.Kill($true)` (tree), set
  `Interrupted` in the normalized result (alongside ExitCode/FullText/...), return the partial
  FullText. A killed process's non-zero exit must NOT be reported as an error when `Interrupted`.

### 3. Turn plumbing (sentinel handling, tested via mocks)

- **`Invoke-GenAIChatTurn`**: passes `{ Test-GenAITuiInterrupt }` as `-ShouldStop` (only when the TUI
  is active). On an `Interrupted` stream result: **do NOT fall back to buffered**; flush the partial
  line to `-OnLine`; commit history DELIBERATELY — `user` msg + `assistant` partial with a trailing
  `` `n[reply interrupted by user]`` marker — but ONLY when the partial is non-empty (an
  empty-partial interrupt commits nothing: clean abort, no dangling user msg — the survey confirmed
  history commits are success-only today). Set `$script:genAILastTurnInterrupted = $true` (reset at
  turn start) for the loop's notice; return the partial (or `$null` when empty).
- **`Invoke-GenAIClaudeTurn`**: an `Interrupted` runProc result bypasses BOTH the exit-code throw and
  the stale-session retry; same history/marker/flag semantics via its normal return.
- **The loop**: after a turn with the flag set, append a dim notice — `✻ Interrupted - partial reply
  kept` / `✻ Interrupted` (empty partial) — role `notice-dim`; the reply-close blank line still
  applies. Timing/usage handling tolerates absent usage.

### 4. The honest esc hint (spinner)

`Start-GenAISpinner` gains `-Hint <string>` (default `''`): when non-empty the job renders
`<frame> <verb>... (<N>s) - <hint>`. The width cap at ALL start/stop sites rises 34 → 44 uniformly
(`[Math]::Max(11, [Math]::Min(44, W - 4))` — uniform so no start/stop blanking mismatch is possible;
narrow terminals still clamp by width). ONLY the two chat-turn spinner starts (plain-chat + Prompt-
command branches) pass `-Hint 'esc stops'`, and only when the turn will actually stream
(`$script:genAIStreamEnabled` and the provider streams) — `/apply`//`/buildfeature`//compaction
spinners never show it (they are not interruptible; the UI must not lie).

## Failure semantics

- Esc during a stall (no chunks flowing): the ReadLineAsync poll notices within ~100ms — interrupt is
  responsive even when the model hangs.
- A REAL stream fault (not interrupt) keeps today's buffered-fallback retry, unchanged.
- Events drained before the Esc replay after the turn (PendingEvents); events after the Esc stay in
  the OS queue as today. Mouse events replay harmlessly (same as today's queued behavior).
- Session save: the loop's existing post-turn `Save-GenAIActiveSession` persists the partial-committed
  history (crash-safe, consistent with every other turn).

## Governance (IL5)

No new execution: aborting our own HTTP request and killing the child process WE spawned. History
commits stay explicit and auditable in shape. No new commands; no env vars. Ships to IL5 unchanged in
posture.

## Testing

- `Test-GenAITuiInterrupt`: mocked reader sequences — `[key-a, Esc]` → true + 1 re-queued; `[mouse,
  key-b, empty]` → false + 2 re-queued; TUI inactive → false + 0 reads; Esc-first → true + 0 re-queued.
- Turn plumbing (the real test seam — transports mocked InModuleScope): ChatTurn with an
  Interrupted+partial stream result → history = user + partial + marker, NO buffered call, flag set,
  partial returned; Interrupted+empty → history unchanged, `$null`; non-interrupted fault → buffered
  fallback still fires (regression). ClaudeTurn: Interrupted runProc result → no retry, no throw,
  marker semantics.
- Transport loops (HttpWebRequest/process internals) are the CI-untested layer: the `-ShouldStop`
  default-null path must leave existing stream tests green unchanged; on-box verification for the
  live abort.
- Spinner: hint rendering contract via the existing formatter-tests pattern; all cap changes uniform
  (grep-verified). Full suite + lint 0 Error-severity.

## Out of scope

Interrupting buffered turns (needs async HTTP), interrupting `/task run` mid-pipeline (its gates
already provide stop points), Ctrl+C as interrupt (reserved: copy/clear), and any event-pump
rearchitecture.
