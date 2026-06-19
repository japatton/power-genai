# Session core (workspaces) — Sub-project A — Design

**Date:** 2026-06-18
**Status:** Approved (brainstorm). Next: implementation plan (writing-plans).
**Parent feature:** persistent, switchable **sessions/workspaces** (like claude.ai/code) — decomposed
into A (session core, this spec), B (switcher panel UI), C (startup picker + conversations
reconciliation). This spec is **Sub-project A only**.

## Problem

PowerGenAI has only manual, conversation-only persistence (`/save`/`/load`/`/conversations`/`/resume`
over a `conversations\` JSON store). There is no notion of a **session/workspace** you can switch
between freely — a named unit of work that remembers its conversation, standing context, settings,
and **working directory**, so you can jump from one piece of work to a completely different one and
back without losing context.

## Goals

- A **session** = a named, persistent workspace: conversation history + standing context +
  model/role/provider + a bound **working directory** (a real path you choose).
- A **central registry** so startup enumerates all sessions regardless of where their working dirs
  point (no filesystem crawl).
- Switch freely via `/session switch`, auto-saving the current session and restoring the target
  (history, context, settings, working dir, that dir's `POWERGENAI.md`).
- The active session's working directory drives `!`/`/run`, `/export`, `/attach`, and per-directory
  `POWERGENAI.md` — **without mutating the host shell's cwd** after PowerGenAI exits.
- Decision logic **pure and unit-tested**; FS I/O tested via TestDrive; existing suite stays green.

## Non-goals (Sub-project A)

- The switcher **panel UI** (right sidebar) — that's Sub-project B.
- A launch-time **session picker** / resume-or-new prompt — Sub-project C (A resumes the
  most-recently-used session automatically).
- **Reconciling** with `/save`/`/load`/`/conversations`/`/resume` — Sub-project C (A is additive;
  those commands are left untouched).
- `/buildfeature` output relocation — it generates **module** commands (must land in the module to
  load), so it stays module-level, out of session scope.
- Changing the host shell's global working directory (we use an internal session cwd).

## Decisions (resolved in brainstorm)

1. **Full workspace** sessions (conversation + context + settings + working dir).
2. **User-chosen working directory** per session (bound at creation; default = launch cwd or a given
   path). The directory can be anywhere on disk.
3. **Central registry** under `%APPDATA%\PowerGenAI\Sessions\` holds each session's metadata +
   conversation + context; the working dir is just a referenced path.
4. **Internal session cwd** — PowerGenAI runs `!`/`/run`/exports/attachments and loads
   `POWERGENAI.md` against the session working dir via `Push`/`Pop-Location`, never mutating the host
   shell's cwd after exit.
5. **Startup resumes the most-recently-used session** (or auto-creates a `default` bound to the launch
   cwd if none exist).
6. **Session records are self-contained** (hold the conversation), not pointers into the old
   `conversations\` store.

## Architecture

### Storage & central registry

`%APPDATA%\PowerGenAI\Sessions\<safe-name>\session.json` — one record per session:
```
@{
    Name        = '<display name>'
    WorkingDir  = 'C:\full\path\to\bound\dir'
    Created     = '<ISO 8601>'
    LastUsed    = '<ISO 8601>'
    Pinned      = $false
    Model       = '<model id>'   ; Role = '<role name or null>' ; Provider = '<provider or null>'
    Messages    = @( @{ role; content }, ... )   # full conversation history, INCLUDING any
                                                 # standing-context system turns (/context appends
                                                 # a system message to the history today)
}
```
Standing context is already part of the conversation (system-role turns added by `/context`), so the
record stores only `Messages` — no separate context field. Per-directory `POWERGENAI.md` context is
*derived* from `WorkingDir` at load time, not stored in the record.
`<safe-name>` is the display name run through the existing save-name sanitizer (reused from
`Save-GenAIConversation`). Timestamps are **passed in** by callers (the module cannot call
`Get-Date` inside pure helpers used by tests — but these are impure command/loop functions, so they
may use `Get-Date` directly; the *pure* helpers take values as parameters).

### Pure / IO helpers (Private)

| Helper | Purity | Responsibility |
|---|---|---|
| `Get-GenAISessionPath` | IO (env) | The registry dir `%APPDATA%\PowerGenAI\Sessions` (USERPROFILE/TEMP fallback), mirroring `Get-GenAIConversationPath`. |
| `Import-GenAISession -Name` | IO | Load one record (`$null` on missing/corrupt; never throws). |
| `Save-GenAISession -Session` | IO | Write one record (creates the registry + per-session dir). |
| `Get-GenAISessionList` | IO | Enumerate `Sessions\*\session.json` → records sorted Pinned desc, then LastUsed desc. |
| `New-GenAISessionRecord -Name -WorkingDir -Model [-Role] [-Provider] -Now` | pure | Build a fresh record (empty Messages). |
| `Set-GenAISessionPinned -Session -Pinned` / rename / remove helpers | pure where possible | Field mutators returning the updated record. |
| `ConvertTo-GenAISessionSafeName -Name` | pure | Sanitize a display name to a folder-safe name (reuse the `/save` rule). |

### Active-session state

- `$script:genAIActiveSession` — the live record (its `WorkingDir` is the session cwd).
- `$script:genAISessionWorkingDir` — convenience copy of the active working dir.
- The existing live state (`$script:genAIChatHistory`, the context turns inside it, `genAIActiveModel`,
  `genAIActiveRole`, `genAIProvider`) is the working copy; **snapshotting** it into the active record
  (and writing) happens on: each successful AI turn, `/session switch`, `/session` mutations, and
  session end.

### `/session` command (`Set-GenAISession`, registered `/session`)

Subcommands (first token after `/session`):
- *(none)* / `list` → list sessions: pinned first, then recent; active marked `*`; show name +
  working dir + relative last-used.
- `new <name> [path]` → create a session bound to `path` (default = current session working dir or the
  launch cwd), switch to it (fresh empty conversation).
- `switch <name>` → save current, load target (see semantics below).
- `rename <old> <new>` → rename (folder + record `Name`); if `<old>` omitted, rename the active one.
- `rm <name>` → delete the session (registry dir). Refuse to delete the active session unless another
  exists to fall back to; never leave zero sessions (recreate `default`).
- `pin <name>` / `unpin <name>` → toggle `Pinned`.
Unknown subcommand / missing session → a `notice-warn` message; no change.

### Switching semantics

`switch <name>`:
1. **Save current**: snapshot live history/context/model/role/provider into `$script:genAIActiveSession`,
   set its `LastUsed`, write it.
2. **Load target** via `Import-GenAISession`; if `$null`/corrupt → warn and keep the current session
   (abort).
3. **Apply**: replace `$script:genAIChatHistory` (which includes any context system turns),
   `genAIActiveModel`, `genAIActiveRole`, `genAIProvider` from the record; set
   `$script:genAIActiveSession` + `$script:genAISessionWorkingDir`;
   set the target's `LastUsed`; reload `POWERGENAI.md` from the new working dir
   (`Import-GenAIProjectContext -LocalPath`), updating `$script:genAIProjectContext`.
4. In the TUI, force a repaint; print a confirmation line.

### Working-directory integration (the wire points)

- **`!`/`/run`**: `Invoke-GenAINativeCommand` gains `-WorkingDirectory`; when set, it runs inside
  `Push-Location $WorkingDirectory` / `Pop-Location` (in `finally`). The TUI loop and classic
  dispatcher pass `$script:genAISessionWorkingDir`. Host cwd is restored after each command and never
  changed after exit.
- **`POWERGENAI.md`**: on switch + startup, `Import-GenAIProjectContext -LocalPath (Join-Path
  $sessionWorkingDir 'POWERGENAI.md')`.
- **`/export`**: default output path → the session working dir (was `%APPDATA%\exports`); a relative
  `path` arg resolves against the session working dir.
- **`/attach`**: a relative file path resolves against the session working dir (absolute paths
  unchanged).

### Startup behavior (Start-GenAIChat)

After provider/theme setup, before the loop:
1. `Get-GenAISessionList`; if non-empty → activate `[0]` (most-recently-used): load it, set live state +
   working dir, load its `POWERGENAI.md`.
2. If empty → `New-GenAISessionRecord -Name 'default' -WorkingDir (launch cwd)`, save, activate.
3. The banner/notice shows the active session name + working dir.
(A real picker / resume-or-new prompt is Sub-project C.)

### Relationship to existing conversations

Additive. `/save`/`/load`/`/conversations`/`/resume` and the `conversations\` store are **untouched**
in A. Sessions are the new primary persistence; Sub-project C decides whether to bridge or deprecate
the conversation commands.

## Testing

Pure + IO-via-TestDrive, no network/host:
- `ConvertTo-GenAISessionSafeName`: sanitization (spaces, illegal chars, collisions handled by caller).
- `New-GenAISessionRecord`: shape, empty Messages, fields set, timestamps from `-Now`.
- `Save`/`Import-GenAISession` round-trip (TestDrive registry); corrupt/missing → `$null` no-throw.
- `Get-GenAISessionList`: sort order Pinned desc then LastUsed desc; tolerates a bad record.
- Mutators: pin/unpin/rename/remove field effects.
- `Set-GenAISession` switch: save-current-then-load-target round-trip restores history/context/
  settings/working dir; corrupt target aborts and keeps current; `new`/`rm`/`rename`/`pin` behaviors;
  `rm` never leaves zero sessions.
- `Invoke-GenAINativeCommand -WorkingDirectory`: runs in that dir and restores the original cwd after
  (and on error, via `finally`).
- Startup: most-recently-used activated; empty → `default` created bound to cwd. (Driven through
  `Start-GenAIChat` with the TUI loop mocked, like the existing init-order regression test.)

Thin native/render layers stay CI-untested.

## Risks & mitigations

- **Startup behavior change** (resume last session vs fresh): flagged; if undesired, gate behind an
  opt-out env var — but the brainstorm chose resume-last. Tested via the Start-GenAIChat harness.
- **Working-dir restore**: the `Push`/`Pop-Location` must always restore (use `finally`); unit-tested
  including the error path.
- **Never zero sessions / never delete the active without a fallback**: explicit guard + test.
- **Corrupt record**: `Import-GenAISession` returns `$null` (no throw); `switch` aborts and keeps the
  current session; `Get-GenAISessionList` skips bad records.
- **Redundancy with conversations** until C: acknowledged, additive by design.
- **Name sanitization / collisions**: reuse the proven `/save` sanitizer; `new` disambiguates or
  refuses a name whose folder already exists (caller-level).

## Deploy boundary

All new code is `Private/` + one `Public/` command + edits to `Start-GenAIChat` /
`Invoke-GenAINativeCommand` / the TUI loop / `/export` / `/attach` — ships to IL5. The `Sessions\`
store is runtime user data (like `conversations\`). No network; `!`/`/run` remains human-typed-only
(the session cwd only changes *where* a human-typed command runs, never *what* runs). `docs/` and
`tests/` remain dev-only.

## Out of scope / future (B, C, and beyond)

Switcher sidebar panel (B); launch-time picker + resume-or-new + conversations reconciliation (C);
per-session model/provider auto-switching UX polish; exporting/importing a session; session search.
