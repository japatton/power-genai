# Claude-Provider Token Streaming Design

**Date:** 2026-06-14
**Status:** Approved
**Goal:** The claude provider streams tokens as they arrive (like the HTTP providers) instead of
returning the whole reply at once - via `claude -p --output-format stream-json`. The buffered
turn stays as the fallback; the `/stream` toggle controls it; the header STREAM badge becomes
meaningful for claude.

## Decisions (user-approved)

- Stream-json parsing into the SAME ConvertTo-GenAIStreamLine reducer the HTTP path uses, so
  claude tokens render identically (colorized markdown lines).
- Buffered path RETAINED as the fallback on any streaming failure; `/stream` off uses buffered.
- The pure parser (the part that's easy to get wrong) is fully unit-tested; the subprocess
  line-streamer is thin/untested (real-CLI), like the existing Invoke-GenAIClaudeCliProcess.

## Constraints

- The pure-chat SAFETY FLAGS are preserved verbatim in BOTH paths: `--tools ""`,
  `--disallowedTools mcp__*`, `--safe-mode`. Session-threading (`--resume`) and the
  failed-resume recovery (reset + retry fresh with flattened history) are preserved. Only the
  `--output-format` and the process call differ between buffered and streaming.
- No new endpoints (the claude CLI is the backend); the standing system prompt still travels via
  `--system-prompt-file` (the fresh-turn args). IL5: no generated code executes; this is chat.
- Tests never spawn the real claude binary: the parser is pure; the turn/chat logic is tested by
  mocking the process wrappers (Invoke-GenAIClaudeCliProcess / Invoke-GenAIClaudeStreamProcess).

## Design

### 1. Pure parser - `ConvertFrom-GenAIClaudeStreamLine` (tested)

Mirrors `ConvertFrom-GenAIStreamChunk` (the HTTP SSE parser). One stream-json line ->
`@{ Text; Done; SessionId; Usage; IsError }`. Never throws.
- `type='stream_event'` AND `event.type='content_block_delta'` AND `event.delta.type='text_delta'`
  -> `Text = event.delta.text`.
- `type='result'` -> `Done=$true`; `SessionId=session_id`; `Usage` mapped to the OpenAI shape
  (`input_tokens`->prompt_tokens, `output_tokens`->completion_tokens, total = sum) when present;
  `IsError=[bool]is_error`.
- system/init, assistant snapshots, blank/keep-alive, malformed JSON -> all defaults
  (`Text=''; Done=$false`).

### 2. Thin native streamer - `Invoke-GenAIClaudeStreamProcess` (CI-untested)

`Invoke-GenAIClaudeStreamProcess -ArgumentList <string[]> -StdinText <string> -OnChunk <scriptblock>`:
- `System.Diagnostics.Process` with `ProcessStartInfo` (FileName 'claude'; the args added via
  `ArgumentList` so the empty `--tools ""` value is passed correctly; RedirectStandardInput/Output;
  UseShellExecute false; StandardOutputEncoding UTF-8).
- Write `StdinText` then CLOSE stdin (signals EOF; claude -p drains stdin before generating, so a
  write-then-close avoids the read/write deadlock for normal-size prompts).
- Read stdout line-by-line to EOF: each line -> `ConvertFrom-GenAIClaudeStreamLine`; on a text
  delta fire `& $OnChunk $text` and accumulate the full text; on the `result` event capture
  SessionId/Usage/IsError. WaitForExit.
- Returns `@{ ExitCode; FullText; SessionId; Usage; IsError }`.
- Caveat (documented): a prompt larger than the OS pipe buffer with a CLI that doesn't drain
  stdin first could block - the buffered fallback covers it; prompts are normally small.

### 3. `Invoke-GenAIClaudeTurn` gains streaming (dispatcher refactor)

Add `[scriptblock]$OnChunk` (default `$null`). The output-format and process are chosen by a
local `$runProc { param($Args,$Stdin) }` that returns a UNIFORM
`@{ ExitCode; Result; SessionId; Usage; IsError }`:
- `$OnChunk` null -> buffered: `Invoke-GenAIClaudeCliProcess` + `ConvertFrom-Json` (today's
  behavior); `$baseArgs` use `--output-format json`.
- `$OnChunk` set -> stream: `Invoke-GenAIClaudeStreamProcess ... -OnChunk $OnChunk`; `$baseArgs`
  use `--output-format stream-json --verbose --include-partial-messages`.

The resume/fresh/failed-resume-recovery flow, the safety flags, `--system-prompt-file` (fresh
turns), and the flattened-history-on-fresh logic are UNCHANGED - they just call `$runProc`. After
the run: non-zero exit or IsError -> the existing error/recovery handling; otherwise store
`$script:genAIClaudeSessionId` + `$script:genAILastUsage` (OpenAI-shaped) and return `Result`.
The existing buffered tests (mocking Invoke-GenAIClaudeCliProcess) keep passing - the buffered
branch still calls it.

### 4. `Invoke-GenAIChatTurn` cli branch streams with a buffered fallback

The cli branch mirrors the HTTP branch exactly:
- When `$script:genAIStreamEnabled`: seed a `ConvertTo-GenAIStreamLine` reducer state and call
  `Invoke-GenAIClaudeTurn -UserInput $effectiveInput -OnChunk { feed reducer -> OnLine per line }`,
  then flush. On ANY failure -> a DarkGray notice + fall through to buffered.
- Buffered fallback (or `/stream` off): `Invoke-GenAIClaudeTurn -UserInput $effectiveInput`
  (no OnChunk) and render the whole result through the reducer to OnLine (today's behavior).
- History commit + the one-shot attachment clear are unchanged (commit only on a non-null reply).

### 5. Components

| File | Change |
|---|---|
| `Private/ConvertFrom-GenAIClaudeStreamLine.ps1` | NEW - pure stream-json line parser |
| `Private/Invoke-GenAIClaudeStreamProcess.ps1` | NEW - thin subprocess line-streamer |
| `Private/Invoke-GenAIClaudeTurn.ps1` | MOD - OnChunk param + $runProc dispatcher (buffered/stream); flow otherwise unchanged |
| `Private/Invoke-GenAIChatTurn.ps1` | MOD - cli branch streams with a buffered fallback |
| `tests/Private.ClaudeStreamParse.Tests.ps1` | NEW - the parser |
| `tests/Private.ClaudeTurn.Tests.ps1` | MOD - a streaming-turn test (mock Invoke-GenAIClaudeStreamProcess); existing buffered tests stay green |
| `tests/Private.InvokeGenAIChatTurn.Tests.ps1` | MOD - adapt the cli-routing test (buffered via /stream off) + add a streaming-cli test |
| `CLAUDE.md` | MOD - claude provider now streams |

### Testing strategy

- Parser: text_delta -> Text; result -> Done + SessionId + OpenAI-mapped Usage + IsError;
  system/init -> defaults; malformed/blank -> defaults, no throw.
- Claude turn streaming: mock Invoke-GenAIClaudeStreamProcess to return
  `@{ExitCode=0; FullText='hi'; SessionId='s'; Usage=@{...}; IsError=$false}` and assert: the
  turn passes stream-json args + the safety flags + OnChunk; stores the session id + usage;
  returns 'hi'. A failed stream (ExitCode!=0) on a resumed turn -> reset + fresh-stream retry.
  Existing buffered tests (mock Invoke-GenAIClaudeCliProcess) UNCHANGED and green.
- Chat-turn cli streaming: with the cli provider active + genAIStreamEnabled, mock
  Invoke-GenAIClaudeTurn to fire OnChunk -> OnLine receives the streamed lines, history commits;
  a thrown stream falls back to buffered; /stream off uses buffered directly (adapt the existing
  routing test).
- Full suite green; lint 5/0 baseline. The real claude binary is never spawned in CI.

### Out of scope

Streaming for the buffered fallback's failed-resume retry beyond reusing the same stream path;
partial-message reassembly beyond text_delta; tool-use events (pure chat has no tools); changing
the HTTP providers' streaming.

### Acceptance criteria

1. Full CI green; lint baseline 5/0.
2. The parser unit-proven: text deltas, the result event (Done/SessionId/Usage/IsError),
   non-text events, malformed/blank - never throws.
3. Claude streaming turn unit-proven (mocked streamer): stream-json + safety flags + OnChunk,
   session/usage capture, failed-stream recovery. Buffered tests stay green.
4. Chat-turn cli branch streams with a buffered fallback; /stream toggle respected; existing
   routing test adapted + a streaming test added.
5. SAFETY FLAGS (`--tools ""`/`--disallowedTools mcp__*`/`--safe-mode`) present in BOTH paths;
   session-threading + recovery preserved; IL5 invariants intact.
6. CLAUDE.md notes claude streaming.
