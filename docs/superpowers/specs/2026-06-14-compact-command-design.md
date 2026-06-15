# /compact - Semantic Context Compaction Design

**Date:** 2026-06-14
**Status:** Approved
**Goal:** `/compact [focus]` replaces the bulk of conversation history with an AI-generated
summary while keeping the most recent exchanges verbatim - semantic compaction instead of
`Limit-GenAIHistory`'s silent oldest-drop. Lets long triage/build sessions continue without
losing the early high-signal context.

## Decisions (user-approved)

- Manual command only (no auto-compaction-at-threshold).
- Keep the last 2 exchanges (4 messages) verbatim; summarize everything before into ONE
  system-role message prepended to the kept turns.
- Summarize via Invoke-GenAIBuildCall (the provider-agnostic one-shot) on the fast model
  (Get-GenAIFastModel), so it works on stark/ollama/openwebui/claude.
- The claude provider threads history server-side via --resume, so /compact also resets
  $script:genAIClaudeSessionId - the next claude turn re-sends the compacted local history
  as a fresh session, making compaction real there too.

## Constraints

- IL5: no new endpoints; the summarize call goes through the existing provider layer
  (Invoke-GenAIBuildCall -> Invoke-GenAIRestCall / claude one-shot). No generated code executes.
- The standing system prompt (active /role + POWERGENAI.md) lives OUTSIDE history (prepended
  per turn by Get-GenAISystemPrompt) - /compact never touches it. The summary is a separate
  system-role message stored IN history.
- /save, /load, /retry all operate on the compacted history unchanged.
- Tests never hit the network: the summarize call is mocked.

## Design

### 1. Pure helpers (tested)

- `Get-GenAICompactionMessages -History [-Focus]` -> the messages array for the summarizer:
  a system instruction ("You compress conversations. Preserve key decisions, facts, names,
  and unresolved questions. Be faithful and concise (<= ~600 tokens). Output only the
  summary." + optional "Focus on: <focus>.") and a single user message containing the
  flattened transcript to summarize (role-tagged lines). Pure.
- `Get-GenAICompactedHistory -History -Summary [-KeepRecent 4]` -> the new history array:
  `@{ role='system'; content='[Earlier conversation summary]' + "`n" + $Summary }` followed
  by the last `KeepRecent` entries of the ORIGINAL history verbatim. Pure. (KeepRecent counts
  raw messages; 4 = ~2 exchanges. The kept tail is taken from the messages BEFORE the summary
  is prepended.)

### 2. The command - `Set-GenAICompaction` (/compact)

New Public `Set-GenAICompaction -CommandInput` (registered /compact, Action type):
- Guard: if `@($script:genAIChatHistory).Count -le 5` (nothing meaningful to compress beyond
  the kept tail) -> "Nothing to compact yet (need more than a few turns)." and return.
- Build the summarizer messages from ALL but the last KeepRecent messages
  (`$toSummarize = history[0..(count-KeepRecent-1)]`); `$focus = $CommandInput.Trim()`.
- Call: TUI-gated spinner (Start/Stop-GenAISpinner at row Height-1 col 3, same as the
  buildfeature generation spinner) wrapping
  `$summary = Invoke-GenAIBuildCall -Messages (Get-GenAICompactionMessages -History $toSummarize -Focus $focus) -Model (Get-GenAIFastModel) -Temperature 0.2 -MaxTokens 800`.
  On failure (catch) -> "Compaction failed: <msg>. History unchanged." and return (history
  intact).
- On success: `$script:genAIChatHistory = Get-GenAICompactedHistory -History $script:genAIChatHistory -Summary $summary -KeepRecent 4`; reset `$script:genAIClaudeSessionId = $null`;
  print before->after: "Compacted N turns into a summary + 4 recent (was M, now K messages)."
- Output via Write-Host (captured Action: rendered after the call; the spinner - a direct
  console-write thread - animates during the wait and is stopped before the command returns,
  so it never coexists with the post-return capture render).

### 3. Components

| File | Change |
|---|---|
| `Private/Get-GenAICompaction.ps1` | NEW - Get-GenAICompactionMessages + Get-GenAICompactedHistory (pure) |
| `Public/Set-GenAICompaction.ps1` | NEW - /compact command |
| `CLAUDE.md` | MOD - /compact in the QoL/architecture notes |
| `tests/Private.Compaction.Tests.ps1` | NEW - the two pure helpers |
| `tests/Public.SetGenAICompaction.Tests.ps1` | NEW - guard, summarize-and-replace (mocked), claude-session reset, failure-keeps-history |

### Testing strategy

- Get-GenAICompactionMessages: messages[0].role='system' with the compress instruction;
  focus appended when given; the user message contains the flattened transcript (role tags +
  content). Pure assertions.
- Get-GenAICompactedHistory: result[0] is the summary system message; the tail is the last
  KeepRecent ORIGINAL messages verbatim; total length = 1 + KeepRecent; a history shorter than
  KeepRecent keeps what exists.
- Set-GenAICompaction: registered /compact; short-history guard (no Invoke-GenAIBuildCall call,
  history unchanged); mocked Invoke-GenAIBuildCall returns a summary -> history replaced
  (count shrinks, [0] is the summary), genAIClaudeSessionId nulled; mocked failure -> history
  UNCHANGED + notice. Gateway never hit (Invoke-GenAIBuildCall mocked).

### Out of scope

Auto-compaction at a token threshold; a --dry-run preview; configurable KeepRecent via a flag
(constant for now); compacting the standing system prompt.

### Acceptance criteria

1. Full CI green; lint baseline 5/0.
2. The two pure helpers unit-proven (message shape, keep/replace transform, edge sizes).
3. /compact: short-history guard, summarize-and-replace, claude-session reset, failure leaves
   history intact - all unit-proven with the summarize call mocked.
4. Provider-agnostic (goes through Invoke-GenAIBuildCall); IL5 invariants intact.
5. CLAUDE.md documents /compact.
