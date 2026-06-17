# Save Auto-Naming + /rename Design

**Date:** 2026-06-16
**Status:** Approved
**Goal:** `/save` with no name generates a concise, descriptive title from the conversation via the
fast model (instead of a bare timestamp), with a graceful timestamp fallback. A new `/rename`
command fixes a name after the fact. Research rank 7 ("always auto-generate, let the user override").

## Decisions (user-approved)

- Auto-generate ONLY when `/save` is given no name. A user-supplied name always wins (the override).
- The fast-model call is provider-agnostic via `Invoke-GenAIBuildCall` + `Get-GenAIFastModel`,
  spinner-gated in the TUI — mirrors `/compact` exactly.
- Any failure (exception, timeout, empty/garbage output, history too short) falls back to the
  existing timestamp default. Auto-naming never blocks or breaks a save.
- The auto-named path never silently overwrites an existing save (it disambiguates with `-2`,
  `-3`...). A user-supplied name keeps today's overwrite behavior (explicit intent).
- `/rename <newname>` renames the "current" conversation on disk — the one most recently saved or
  loaded this session (tracked in `$script:genAICurrentConversation`). It refuses to clobber an
  existing file and reports a clear notice when there is nothing to rename.

## Constraints

- Golden rules intact: no hardcoded model id (`Get-GenAIFastModel`), one provider choke point
  (`Invoke-GenAIBuildCall`), each Public file self-registers its slash command, UTF-8.
- Pure helpers (title prompt builder + token sanitizer) are unit-tested; the commands are tested
  with `TestDrive` and a mocked `Invoke-GenAIBuildCall`. No network, no real host.
- Existing save/load tests stay green: the round-trip test saves WITH a name (`'rt'`), so it never
  touches the auto path; the empty-history test returns before any call.

## Design

### 1. Pure helpers — `Private/Get-GenAITitle.ps1` (NEW, tested)

Two pure functions, no I/O:

**`Get-GenAITitleMessages -History`** → an OpenAI-style messages array that asks for a short title.
- System: instruct a 3-6 word, lowercase, hyphen/space-separated descriptive title suitable as a
  filename; output ONLY the title, no quotes, no punctuation beyond spaces/hyphens, no preamble.
- User: a role-tagged transcript of the FIRST few turns (cap at the first 6 messages — the opening
  exchange names the conversation; later turns add cost without improving the title). Each message
  content is truncated to ~400 chars so a long first turn can't blow the budget.
- Returns `@( @{role='system';content=...}, @{role='user';content=...} )`. Mirrors
  `Get-GenAICompactionMessages`.

**`ConvertTo-GenAITitleToken -Text`** → a safe filename token (string; `''` when nothing usable).
- Take the first non-blank line; strip surrounding quotes/backticks and a leading `#`/markdown.
- Lowercase; replace any run of whitespace with a single `-`.
- Remove every character outside `[a-z0-9._-]`; collapse repeated `-`/`_`/`.`; trim leading/trailing
  separators.
- Cap length at 48 chars (trim back to a separator boundary if possible).
- Return `''` if nothing remains — the caller then falls back to the timestamp.

### 2. `Public/Save-GenAIConversation.ps1` (MOD)

The no-name branch (currently `$name = 'session-' + timestamp`) becomes:

```
$name = ([string]$CommandInput).Trim()
$autoNamed = $false
if ([string]::IsNullOrWhiteSpace($name)) {
    $name = Get-GenAIAutoTitle -History $hist      # helper below; '' on any failure
    if ([string]::IsNullOrWhiteSpace($name)) { $name = 'session-' + (Get-Date -Format 'yyyyMMdd-HHmmss') }
    else { $autoNamed = $true }
}
$name = ($name -replace '[^\w\.-]', '_')           # existing final safety net (unchanged)
```

`Get-GenAIAutoTitle -History $hist` is a small local/private function (in `Get-GenAITitle.ps1`) that:
- Returns `''` when `@($History).Count -lt 2` (too short to title — fall back to timestamp).
- Builds messages with `Get-GenAITitleMessages`, spinner-gates (the exact `/compact` block:
  `if ($script:genAITuiActive -and $script:genAITuiState) { Start-GenAISpinner ... }` +
  `finally { Stop-GenAISpinner ... }`), calls
  `Invoke-GenAIBuildCall -Messages $m -Model (Get-GenAIFastModel) -Temperature 0.3 -MaxTokens 30`
  inside try/catch (catch → return `''`).
- Returns `ConvertTo-GenAITitleToken -Text $raw` (which is `''` on garbage).

Collision-safe auto path: when `$autoNamed`, if `<name>.json` exists, append `-2`, `-3`... until a
free name is found (so an auto title never clobbers a prior save). The named path keeps today's
overwrite-in-place behavior.

After a successful write, set `$script:genAICurrentConversation = $name` (used by `/rename`). The
success line notes the auto title when one was generated:
`• Saved 6 turns as 'firewall-rdp-triage' to <path>`.

### 3. `Public/Import-GenAIConversation.ps1` (MOD)

On a successful load, after replacing the history, set
`$script:genAICurrentConversation = $safe` (the loaded file's token) so `/rename` can rename a just-
loaded conversation. One line; no other behavior changes.

### 4. `Public/Rename-GenAIConversation.ps1` (NEW) — `/rename <newname>`

- No `$script:genAICurrentConversation` → `• Nothing to rename yet — /save or /load a conversation
  first.` (Yellow), return.
- Empty new name → `• Usage: /rename <newname>` (Yellow), return.
- Sanitize the new name with the same rule as save: `($new -replace '[^\w\.-]', '_')`.
- `$old = Join-Path (Get-GenAIConversationPath) ($current + '.json')`;
  `$dest = Join-Path $dir ($newToken + '.json')`.
- Old file missing → `• The current conversation file is gone; nothing to rename.` (Red), return.
- `$newToken -eq $current` → `• Already named '<current>'.` (Yellow), return.
- Dest exists → `• A conversation named '<newToken>' already exists; pick another name.` (Red),
  return (never clobber).
- Else `Move-Item -LiteralPath $old -Destination $dest -ErrorAction Stop` in try/catch; on success
  `$script:genAICurrentConversation = $newToken` and `• Renamed to '<newToken>'.` (Green). Catch →
  `• Could not rename: <msg>` (Red).
- Register `/rename` (Type 'Action').

### 5. Initialize `$script:genAICurrentConversation`

Add `$script:genAICurrentConversation = $null` to the SHARED session-state init in
`Public/Start-GenAIChat.ps1` — right after `$script:genAIInteractiveCommands = @('buildfeature')`
(line ~58, before the `if ($useTui)` branch) so BOTH the TUI and classic paths reset it on a fresh
session.

### Components

| File | Change |
|---|---|
| `Private/Get-GenAITitle.ps1` | NEW — `Get-GenAITitleMessages` (pure), `ConvertTo-GenAITitleToken` (pure), `Get-GenAIAutoTitle` (the spinner-gated fast-model call) |
| `Public/Save-GenAIConversation.ps1` | MOD — no-name path auto-titles with timestamp fallback; collision-safe auto path; sets `genAICurrentConversation`; success line names the auto title |
| `Public/Import-GenAIConversation.ps1` | MOD — successful load sets `genAICurrentConversation` |
| `Public/Rename-GenAIConversation.ps1` | NEW — `/rename` command |
| `Public/Start-GenAIChat.ps1` | MOD — shared init `$script:genAICurrentConversation = $null` (after line ~58) |
| `tests/Private.Title.Tests.ps1` | NEW — the two pure helpers + `Get-GenAIAutoTitle` (mock `Invoke-GenAIBuildCall`) |
| `tests/Public.Conversations.Tests.ps1` | MOD — add: no-name save auto-titles (mock build call); failed build call falls back to timestamp; auto path disambiguates a collision; `/rename` happy path + guards; existing tests stay green |
| `CLAUDE.md` | MOD — note `/save` auto-naming + `/rename` |

### Testing strategy

- `ConvertTo-GenAITitleToken`: `"Firewall RDP Investigation"` → `firewall-rdp-investigation`;
  quotes/backticks/`#` stripped; multi-line takes the first line; punctuation removed; very long
  input capped; pure-garbage/empty → `''`.
- `Get-GenAITitleMessages`: returns system+user; caps to the first 6 turns; truncates long content;
  pure (does not mutate input).
- `Get-GenAIAutoTitle`: mock `Invoke-GenAIBuildCall` to return `'Firewall RDP Investigation'` →
  `firewall-rdp-investigation`; mock it to THROW → `''`; history of 1 message → `''` (no call —
  assert `Invoke-GenAIBuildCall` not called).
- Save: no-name + mocked build call → file named from the title, `genAICurrentConversation` set;
  mocked build call throws → a `session-*.json` exists (timestamp fallback); auto path with an
  existing `firewall-rdp-investigation.json` → writes `firewall-rdp-investigation-2.json`.
- Load: successful load sets `genAICurrentConversation`.
- Rename: with `genAICurrentConversation` set + the file present, `/rename newname` moves the file
  and updates the var; nothing-set → notice, no file change; dest-exists → notice, no clobber.
- Full suite green; lint 5/0 baseline. No network, no real host.

### Out of scope

- Re-titling on every save (only the no-name path); titling from mid-conversation context beyond the
  first 6 turns; a `/rename <old> <new>` two-arg form (rename targets the tracked current file);
  surfacing the current name in the header.

### Acceptance criteria

1. Full CI green; lint baseline 5/0.
2. `/save` with no name produces a descriptive title file when the fast model answers, and a
   `session-<timestamp>.json` when it does not (proven by mocked build call: success + throw).
3. The auto path never overwrites an existing save (collision → `-2`); a user-supplied name still
   overwrites in place.
4. `/rename` moves the current conversation file, refuses to clobber, and reports clear notices for
   the nothing-to-rename / already-named / dest-exists cases.
5. `/load` and `/save` both set `$script:genAICurrentConversation`; it is initialized in session
   state.
6. The two pure helpers are unit-proven; commands proven with `TestDrive` + a mocked build call.
7. CLAUDE.md notes `/save` auto-naming and `/rename`.
