# Retire the conversations store — Design

**Date:** 2026-06-20
**Status:** Approved (brainstorm). Next: implementation plan (writing-plans).
**Parent:** the sessions epic (A core, B switcher, C finishing). Sub-project C *deprecated* the six
conversation commands; this retires them — migrating the old `conversations\` store into sessions and
removing the commands so sessions are the sole persistence mechanism.

## Problem

`/save`/`/load`/`/conversations`/`/resume`/`/history`/`/rename` and the `%APPDATA%\PowerGenAI\
conversations\<name>.json` store predate sessions and now overlap them. Sub-project C marked the
commands deprecated (notice + hidden from `/help`/dropdown) but left them runnable and the store
intact. With sessions established as the primary, switchable persistence, it is time to migrate any
saved conversations into the session registry and remove the redundant commands.

## Goal

A one-time, idempotent startup migration that imports every saved conversation into the session
registry (no data loss), followed by removal of the six deprecated commands. `/export` (the Markdown
transcript) is unaffected. `/doctor` reports sessions instead of conversations.

## Non-goals

- Touching `/export` (`Export-GenAIConversation`) — it writes a Markdown transcript of the current
  chat and is independent of the `conversations\` store.
- Removing shared helpers still in use: `Get-GenAIConversationPath` (needed by the migration and by
  `/doctor`'s probe of the source dir) and `Get-GenAITitle` (a general fast-model titling helper with
  its own tests).
- An on-demand "import conversations" command (migration is automatic at startup).
- Documentation updates (CLAUDE.md, README, `docs/claude-code-parity.md`) — handled in the follow-up
  documentation sweep, not here.
- Backfilling a `WorkingDir` per conversation (they have none; all migrate to the launch cwd).

## Decisions (resolved in brainstorm)

1. **Migrate + remove** — import then delete the six commands.
2. **Auto-migrate at startup**, idempotent, before the session-activation/picker block.
3. **Migrated saves dated by the file's mtime** (so old saves sort below current work, not flooding the
   top) and **the `conversations\` folder is renamed to `conversations.migrated\`** as the done-marker
   and a retained backup.
4. **Name collisions suffixed** `-2`, `-3`, … against existing session names.
5. **`/doctor` repointed** from the conversations dir to a Sessions count.

## Architecture

### `ConvertTo-GenAISessionRecordFromConversation` (Private, PURE)

```
ConvertTo-GenAISessionRecordFromConversation -Conversation <object> -Name <string>
    -WorkingDir <string> -Model <string> -Now <string> -> <session record hashtable>
```
- `-Conversation` is the parsed JSON: either the wrapper `@{ messages = @(...); role = '<name>' }` or a
  legacy bare array of `@{ role; content }`. The function normalizes both: pulls `messages` (or treats
  the whole value as the array), keeps only entries with a `role` and non-null `content` as
  `@{ role = [string]; content = [string] }`, and extracts the saved role name when present.
- Returns the `New-GenAISessionRecord` shape: `@{ Name; WorkingDir; Created = $Now; LastUsed = $Now;
  Pinned = $false; Model; Role = <saved role or $null>; Provider = $null; Messages = <normalized> }`.
  (`-Now` is passed in — the caller supplies the file's mtime as an ISO 8601 string — so the function
  stays pure.)
- Pure: no I/O; same inputs → same record.

### `Invoke-GenAIConversationMigration` (Private, IO)

```
Invoke-GenAIConversationMigration [-Root <string>] -> [int]  # count migrated
```
- `-Root` defaults to `Get-GenAIConversationPath` (the `conversations\` dir); `-Root` lets tests point
  at a TestDrive dir. The session registry root is `Get-GenAISessionPath` (mocked in tests).
- If the dir does not exist or has no `*.json` → return 0 (no-op).
- For each `*.json` (sorted for determinism): read + `ConvertFrom-Json` (skip unreadable/corrupt with a
  `Write-Verbose`, continue); derive the session name from the file base name via
  `ConvertTo-GenAISessionSafeName`; if a session of that name already exists
  (`Import-GenAISession`), suffix `-2`, `-3`, …; build the record via
  `ConvertTo-GenAISessionRecordFromConversation` with `-Now` = the file's `LastWriteTime` (ISO 8601,
  round-trip), `-WorkingDir` = the launch cwd (passed by the caller as the current location),
  `-Model` = `Get-GenAIDefaultModel`; `Save-GenAISession`.
- After processing, **rename the dir to `<parent>\conversations.migrated\`** (the done-marker +
  backup). If that target already exists (an earlier partial run), fall back to a timestamped sibling
  so the rename always succeeds. Wrap the whole pass so it never throws (a failure leaves the dir in
  place to retry next launch; per-file failures are skipped).
- Returns the number of conversations migrated (for the optional startup notice).
- Does NOT change `$script:genAIActiveSession` or any live state.

### Startup wiring (`Start-GenAIChat`)

- Call `Invoke-GenAIConversationMigration` (with the launch cwd) **before** the session-activation /
  picker block, so migrated sessions appear in `Get-GenAISessionList` for the picker and resume. If it
  returns > 0, print a one-line `DarkGray` notice (e.g. "Migrated N saved conversation(s) into
  sessions.").
- Remove the now-dead `$script:genAICurrentConversation = $null` initialization line (and its comment);
  nothing sets or reads it after the command removals.

### Command removal

Delete these files (functions + their `Register-GenAISlashCommand` calls):
- `Public/Save-GenAIConversation.ps1` (`/save`)
- `Public/Import-GenAIConversation.ps1` (`/load`, `/conversations`)
- `Public/Resume-GenAIConversation.ps1` (`/resume`)
- `Public/Search-GenAIConversation.ps1` (`/history`)
- `Public/Rename-GenAIConversation.ps1` (`/rename`)

If `PowerGenAI.psd1` `FunctionsToExport` lists any of these by name, remove those entries (if it uses a
wildcard, no manifest change). `/help` and the slash dropdown are registry-derived, so the commands
disappear automatically. `Get-GenAIConversationPath` and `Get-GenAITitle` remain (still used by the
migration / `/doctor` / titling).

### `/doctor` update (`Get-GenAIDoctor`)

Replace the "Conversations directory (existence + saved *.json count)" health line with a **Sessions**
line: `[OK] Sessions: <N>` using `@(Get-GenAISessionList).Count` (and the registry path from
`Get-GenAISessionPath`). Update the function's CBH to match. The conversations probe is removed.

## Testing

Pure + IO-via-TestDrive/mocks, no network:
- `ConvertTo-GenAISessionRecordFromConversation`: wrapper shape → record with Messages/Role; legacy
  bare-array shape → record with Role `$null`; skips malformed message entries; `Created`/`LastUsed`
  set from `-Now`; `Provider` null; `Pinned` false; `Model`/`WorkingDir` from params.
- `Invoke-GenAIConversationMigration` (TestDrive `conversations\` + mocked `Get-GenAISessionPath`):
  imports N files → N session records readable via `Get-GenAISessionList`; a name colliding with an
  existing session is suffixed; a corrupt `*.json` is skipped (others still migrate); the dir is
  renamed to `conversations.migrated\`; a second run is a no-op (returns 0, no duplicate sessions);
  empty/absent dir → returns 0.
- `Get-GenAIDoctor`: asserts the Sessions line is emitted (mock `Get-GenAISessionList`); the old
  Conversations assertion is removed.
- Delete obsolete tests: `tests/Public.Conversations.Tests.ps1`, `tests/Public.Resume.Tests.ps1`, and
  the `/history` (Search) portions of `tests/Public.HistoryExport.Tests.ps1` — **keeping** the
  `/export` portions (rename the file to `tests/Public.Export.Tests.ps1` if no `/history` remains).
- The startup-migration wiring is thin glue, verified by the full suite + module load (the existing
  `Start-GenAIChat` tests run with a mocked session path and an empty/absent conversations dir, so
  migration is a no-op there).

## Risks & mitigations

- **Data loss during migration** → originals are retained (folder renamed, not deleted); per-file and
  whole-pass failures never throw and leave the dir to retry.
- **Flooding the session list** → migrated records are dated by file mtime (old saves sink) and
  unpinned; the user can `/session rm` unwanted ones.
- **Re-running migration** → the `conversations\` → `conversations.migrated\` rename makes it
  idempotent (next launch finds no `conversations\`).
- **Name collisions** (e.g. a save named `default` vs the auto `default` session) → suffixed `-2`.
- **Manifest export list** → if `FunctionsToExport` names the removed functions, update it so import
  stays clean; verify the module imports after removal.
- **Existing tests referencing removed commands** → deleted/trimmed in the same tasks; full suite must
  stay green.

## Deploy boundary

All changes are `Private/` (migration helpers) + `Public/` (command removals, `/doctor`, startup
wiring) + possibly `PowerGenAI.psd1` — ships to IL5. Local file I/O only (read `conversations\`, write
the `Sessions\` registry, rename a folder); no network, no code execution. `docs/` and `tests/` remain
dev-only.

## Out of scope / future

Documentation sweep (separate follow-up); pruning `Get-GenAITitle` if it later proves unused;
per-conversation working-dir inference; a user-facing "undo migration" command.
