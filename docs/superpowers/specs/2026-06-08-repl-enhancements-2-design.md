# PowerGenAI — REPL Enhancements, Round 2 Design

**Date:** 2026-06-08
**Status:** Authored autonomously (user delegated while away) — **pending review**
**Branch:** `repl-enhancements` (additive to the streaming/history/line-editor work)

Three more requested features. Same conventions: PS 5.1 only; pure logic in tested Private helpers;
Pester 5 + `InModuleScope`; no network/host in tests; ASCII `.ps1` (BOM only if non-ASCII).

---

## Feature 4 — On-disk input-history persistence

Make the Up/Down command history survive across sessions (today it is session-only).

- `Get-GenAIHistoryPath` (Private): returns `$env:APPDATA\PowerGenAI\history.txt` (falls back to
  `$env:USERPROFILE` if APPDATA is unset). Runtime user data, like `Logs/` — not part of the shipped
  artifact.
- `Import-GenAIInputHistory -Path -Max` (Private, tested): returns the last `Max` non-empty lines from
  the file (or `@()` if missing). Always returns an array.
- `Save-GenAIInputHistory -Path -History -Max` (Private, tested): writes the last `Max` entries to the
  file (UTF-8), creating the directory if needed.
- `Start-GenAIChat`: on start, load `$script:genAIInputHistory` via Import (Max 500) and Save-back the
  trimmed list (bounds the file). On each submitted line, append in-memory (skip consecutive dupes)
  and Save. A `-PersistHistory` bool param (default `$true`) disables it.

**Tests:** Import (temp file → last Max, missing file → empty), Save (writes last Max, creates dir),
Get-GenAIHistoryPath (path under APPDATA\PowerGenAI). Round-trip Save→Import.

---

## Feature 5 — Colorized streaming

Streamed output is currently plain white because the colorizer works on whole lines. Give streaming
the same coloring as the buffered path, at line granularity.

- `Get-GenAILineColor -Line -InCodeBlock` (Private, tested): the per-line color decision extracted
  from `Format-AIResponse` — fence ``` toggles a code block (DarkGray), in-code → Cyan, `#` heading →
  Yellow, `**bold**` → White, else Gray. Returns `@{ Color; InCodeBlock }`.
- Refactor `Format-AIResponse` to use it (behavior-preserving; existing tests stay green).
- `Start-GenAIChat` streaming path: keep a `$script:` line buffer + in-code flag; the OnChunk appends
  chunk text and flushes each COMPLETED line through `Get-GenAILineColor` + `Write-Host`; the trailing
  partial line is flushed when the stream ends. Streaming thus reveals output line-by-line, colored
  (a reasonable trade vs. uncolored token-by-token). Buffered fallback still uses `Format-AIResponse`.

**Tests:** `Get-GenAILineColor` — heading/fence/in-code/bold/plain colors and the code-block state
transitions across lines. (The streaming display glue stays untested, like other host rendering.)

---

## Feature 6 — /model switcher

Switch the active model mid-session.

- `$script:genAIActiveModel` holds the live model; `Start-GenAIChat` seeds it from `-Model` and the
  AI calls use it (so a switch takes effect immediately).
- `Set-GenAIModel` (Public) + `/model` command: `/model` shows the current model; `/model <id>` sets
  `$script:genAIActiveModel`. No gateway validation in v1 (a bad id surfaces as a gateway error on
  the next turn); `/models` still lists what's available.

**Tests:** `Set-GenAIModel` sets `$script:genAIActiveModel`; empty input reports the current model.

---

## Out of scope (YAGNI)
History dedup beyond consecutive; encrypted/rotated history; `/model` autocomplete from the live
model list; recoloring already-streamed text. All clean follow-ups.

## Success criteria
`./build.ps1 -Task CI` green after each feature. New pure helpers unit-tested. `Format-AIResponse`
behavior unchanged. Streaming still falls back to buffered on error.
