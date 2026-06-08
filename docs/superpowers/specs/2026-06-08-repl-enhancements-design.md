# PowerGenAI — REPL & Conversation Enhancements Design

**Date:** 2026-06-08
**Status:** Authored autonomously (user delegated while away) — **pending review**
**Branch:** `repl-enhancements`

Three product features requested together: **streaming responses**, **conversation-history
management**, and **command history + arrow-key line editing**. Implemented lowest-risk-first.
Each follows the repo conventions (PS 5.1 only; pure logic extracted into testable Private helpers;
Pester 5 + `InModuleScope`; no network/host in tests; UTF-8 BOM for any non-ASCII `.ps1`).

> Assumptions (no interactive approval was possible): defaults chosen conservatively; streaming
> defaults ON with automatic fallback to the existing buffered call; nothing changes the IL5
> guarantees (single `api.genai.mil` gateway, Bearer + TLS 1.2, `/buildfeature` + `/run` controls).

---

## Feature 1 — Command history + arrow-key line editing

**Goal:** Upgrade the v1 `Read-GenAILine` (printable / Backspace / Enter / Esc / Tab only, cursor
pinned at end) to a real single-line editor: **Up/Down** recall previous inputs, **Left/Right**
move the cursor, **Home/End** jump, **Backspace/Delete/insert** edit at the cursor, Tab-completion
preserved.

**Design:**
- A pure reducer `Step-GenAILineEditor` (new `Private/`) holds ALL editing logic: given the current
  state `{ Buffer, Cursor, HistoryIndex, Tabbed }`, a key `{ Vk, Char }`, the input-history array,
  and the registered command names, it returns the next state plus an `Action`
  (`Continue | Submit | ListMatches`) and optional `Matches` (for the Tab-list case). Tab uses the
  existing `Get-GenAICommonPrefix`. This is fully unit-testable.
- `Read-GenAILine` becomes a thin loop: read a key → call the reducer → re-render the line via
  `$Host.UI.RawUI.CursorPosition` (remember the input-start position, rewrite buffer, pad one space
  to erase a removed char, reposition the cursor). Rendering stays out of tests (needs a real
  console), mirroring how COM/ICMP are handled.
- Input history is a session list `$script:genAIInputHistory`; `Start-GenAIChat` appends each
  submitted non-empty line. Up walks back, Down walks forward to a blank "new" line. Distinct from
  the conversation history `$script:genAIChatHistory`.

**Keys:** Up 38, Down 40, Left 37, Right 39, Home 36, End 35, Backspace 8, Delete 46, Enter 13,
Esc 27 (clear line), Tab 9.

**Tests:** `Step-GenAILineEditor` — insert at cursor; Backspace/Delete at cursor; Left/Right bounds;
Home/End; Up/Down recall (incl. past-end → blank, past-start clamp); Enter → Submit; Esc → clear;
Tab single-match completion, common-prefix fill, double-Tab → ListMatches.

**Limitations (documented):** single visual line only — no soft-wrap handling for inputs longer than
the console width (rare for commands); no on-disk history persistence (session-only). Both are
reasonable follow-ups.

---

## Feature 2 — Conversation history management (token-aware trim)

**Goal:** Stop unbounded `$script:genAIChatHistory` from eventually overflowing the gateway context
window on long sessions.

**Design:**
- Pure helper `Limit-GenAIHistory -Messages $m -MaxApproxTokens $n` (new `Private/`): returns a
  trimmed message list that (1) **always keeps every `system` message** (user-set `/context`),
  (2) keeps the **most recent** non-system turns whose running size fits the budget, (3) preserves
  order, (4) always keeps the final (newest) user turn even if it alone is large.
- Token estimate is rough: `ceil(chars / 4)` per message (no tokenizer dependency). Good enough to
  bound payload size.
- `Start-GenAIChat` trims the **outbound** payload only (`@(history) + new user turn` → trim →
  send). The full history stays in `$script:genAIChatHistory` for the session; only what is *sent*
  is bounded. Default budget: a `-MaxHistoryTokens` parameter on `Start-GenAIChat`, default
  `12000` (leaves headroom under typical context limits).

**Tests:** `Limit-GenAIHistory` — under budget → unchanged; over budget → drops oldest non-system
first; system messages always retained; newest user turn always retained; order preserved.

---

## Feature 3 — Streaming responses

**Goal:** Print the assistant reply incrementally as it streams, instead of blocking on the full
completion.

**Design:**
- Pure parser `ConvertFrom-GenAIStreamChunk -Line $line` (new `Private/`): given one SSE line,
  return the incremental text from `data: {json}` (`choices[0].delta.content`), `''` for keep-alive/
  non-content lines, and a sentinel for `data: [DONE]`. Unit-tested.
- Streaming transport `Invoke-GenAIStreamCall -Body $body -OnChunk {scriptblock}` (new `Private/`):
  sets `$Body.stream = $true`, POSTs via `[System.Net.HttpWebRequest]` (same URL/Bearer/TLS 1.2 as
  `Invoke-GenAIRestCall`), reads the response stream line-by-line, feeds each through the parser,
  invokes `OnChunk` with new text, accumulates, and returns the full text. The HTTP path itself is
  not unit-tested (like Word COM / ICMP) — the parser is.
- `Start-GenAIChat`: when streaming is on, call the stream path and print chunks live (plain white;
  the markdown colorizer needs whole lines, so streamed output is uncolored by design), then commit
  the accumulated text to history. **On any streaming error, fall back to the existing buffered
  `Invoke-GenAIRestCall` + `Format-AIResponse`** so reliability never regresses. A `-Stream` switch
  on `Start-GenAIChat` (default `$true`) and a `/stream` toggle command control it.
- Other callers (`Get-GenAIModels`, prompt commands, `New-GenAIFeature`, `Invoke-GenAIQuery`) keep
  using the buffered `Invoke-GenAIRestCall` unchanged.

**Tests:** `ConvertFrom-GenAIStreamChunk` — content delta extraction; `[DONE]` sentinel; empty/
keep-alive lines; malformed/no-content JSON → `''`. The live HTTP streaming requires the real
gateway and is flagged **NEEDS LIVE VERIFICATION** (cannot be exercised from CI/sandbox).

**Risk:** the exact SSE shape from `api.genai.mil` is unverified here. The parser targets the
standard OpenAI delta schema; if the gateway differs, only the parser needs adjustment, and the
buffered fallback keeps the REPL working meanwhile.

---

## Out of scope (YAGNI for this batch)
On-disk input-history persistence; model-based history summarization; colorized streaming; soft-wrap
in the line editor; per-session config files. All are clean follow-ups.

## Success criteria
`./build.ps1 -Task CI` green (lint 0 errors; all tests pass) after each feature. New pure helpers
unit-tested. No change to the buffered gateway path used by non-REPL callers. Streaming degrades
gracefully to buffered on error.
