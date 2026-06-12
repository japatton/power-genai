# Top-5 Features Design (roles, history search, attach, project context, export)

**Date:** 2026-06-12
**Status:** Approved (research-driven, decided autonomously per overnight directive)
**Goal:** Close the five highest-evidence feature gaps found by a survey of 12 terminal AI
clients (aichat, mods, shell-gpt, elia, oterm, gptme, aider, Claude Code, gemini-cli, oatmeal,
tenere, parllama): named roles (8/12 competitors), searchable conversation browser (9/12),
one-shot file attachment (7/12), per-directory project context (the Claude-Code/gemini-cli/
aider/gptme pattern), and human-readable conversation export (5/12).

## Autonomous decisions (user asleep; rationale recorded)

- Picked ranks 1-5 from the research as scored (universality x DoD-ops fit x pure-PowerShell
  implementability). Compaction (rank 6), save auto-naming (7), vim-mode (8) deferred.
- Roles are SYSTEM-PROMPT presets only in v1 (no per-role model/temperature: temperature is
  not plumbed through chat turns today - YAGNI).
- A STANDING system prompt (project context + active role) is prepended to the OUTBOUND
  message list per turn (never trimmed by Limit-GenAIHistory, never stored in history). The
  existing /context command (which APPENDS system turns INTO history) composes naturally and
  is untouched.
- /attach is one-shot (consumed by the next successful turn) and capped; stdin piping is out
  of scope (Invoke-GenAIQuery already serves pipelines).
- /history is list+search only; loading stays /load <name> (no interactive picker in v1).
- /export writes Markdown (or clipboard via `/export clip`); JSON resumption stays /save.

## Design

### 1. Standing system prompt (the shared core)

- New Private `Get-GenAISystemPrompt`: composes (in order) `$script:genAIProjectContext`
  (feature 4) and `$script:genAIActiveRole.System` (feature 2), joined by a blank line;
  returns '' when neither is set.
- `Invoke-GenAIChatTurn`: after the trim, when the composition is non-empty:
  `$sendMessages = @(@{ role='system'; content=$systemPrompt }) + $sendMessages` (flat-array
  invariant preserved). HTTP providers get it every turn.
- `Invoke-GenAIClaudeTurn`: the flatten gains a leading `[system]` block when the composition
  is non-empty (first/fresh turns; resumed sessions already carry it).
- ALSO consumed here: `$script:genAIPendingAttachment` (feature 3) - when present, the user
  content for the OUTBOUND turn becomes the fenced attachment block + the typed input; the
  attachment is cleared ONLY on a successful turn (so a gateway failure keeps it for retry).
  The attachment text becomes part of the committed history user turn (it was really sent).

### 2. Roles - `/role`

- Role files: `<name>.md` with optional `---` frontmatter carrying `description:`; the body
  is the system prompt. Locations: built-in `Roles\` (module root, SHIPS - joins the IL5
  deploy boundary) and user `%APPDATA%\PowerGenAI\Roles\` (user wins on name collision).
- New Private `Get-GenAIRolePath` (both dirs), `Get-GenAIRole -Name` (find+parse, throws
  actionable when missing), `Get-GenAIRoleList` (merged dir scan -> @{Name; Description;
  Source}).
- New Public `Set-GenAIRole` (/role): bare lists (active marked); `none` clears; a name
  activates (`$script:genAIActiveRole = @{ Name; System }`) with a confirmation line.
- Two built-in roles ship: `ops-analyst` (defensive Windows ops/triage analyst persona,
  IL-aware caveats) and `ps-engineer` (PowerShell 7 engineering coach persona).
- /save persists the active role NAME alongside the messages; /load restores it when the
  role still resolves (silent skip with a yellow notice otherwise). /clear keeps the role
  (clearing history, not persona); /role none drops it.

### 3. Searchable conversation browser - `/history [query]`

- New Public `Search-GenAIConversation` (/history): scans `Get-GenAIConversationPath` JSONs
  newest-first; bare = table of name / saved date / turn count / first-user-message snippet
  (60 chars); with query = case-insensitive substring over ALL message content, showing
  matching files with per-file match counts and the first matching line snippet. Caps at the
  100 newest files (notice when more exist). Ends with the hint `load one with /load <name>`.

### 4. Project context - `POWERGENAI.md`

- At `Start-GenAIChat` startup: read `%APPDATA%\PowerGenAI\POWERGENAI.md` (global) then
  `.\POWERGENAI.md` (cwd), concatenate (global first, blank-line joined) into
  `$script:genAIProjectContext`; cap 16000 chars with a truncation notice; a DarkGray notice
  line names which files loaded. Absent files -> $null, no notice.
- New Private `Import-GenAIProjectContext` (testable: takes -GlobalPath/-LocalPath overrides).

### 5. One-shot attachment - `/attach [path]`

- New Public `Add-GenAIAttachment` (/attach): with a path - validates existence/size (warn
  and refuse over 200KB), reads raw, stores `$script:genAIPendingAttachment = @{ Path;
  Content }`, prints a size/line summary; bare - shows the pending attachment or 'none';
  `clear` drops it. The next successful chat turn sends it (see §1) as:
  ```
  [Attached file: <path>]
  ```<fenced raw content>```

  <typed message>
  ```
- TUI + classic both inherit the behavior for free (the consumption point is the shared turn).

### 6. Export - `/export [path|clip]`

- New Public `Export-GenAIConversation` (/export): formats `$script:genAIChatHistory` as
  Markdown - YAML frontmatter (exported timestamp, provider, model, turns) then `## User` /
  `## Assistant` / `## System` sections in order. Bare: writes
  `%APPDATA%\PowerGenAI\exports\chat-<yyyyMMdd-HHmmss>.md` and prints the path; a path arg
  writes there; `clip` -> Set-Clipboard. Empty history -> yellow notice, no file.
- New Private `ConvertTo-GenAIMarkdownTranscript` (pure, tested) does the formatting.

## Components

| File | Change |
|---|---|
| `Private/Get-GenAISystemPrompt.ps1` | NEW (composition) |
| `Private/Invoke-GenAIChatTurn.ps1` | MOD (system inject + attachment consume) |
| `Private/Invoke-GenAIClaudeTurn.ps1` | MOD (system in flatten) |
| `Private/Get-GenAIRole.ps1` | NEW (paths, parse, list) |
| `Private/Import-GenAIProjectContext.ps1` | NEW |
| `Private/ConvertTo-GenAIMarkdownTranscript.ps1` | NEW (pure) |
| `Public/Set-GenAIRole.ps1` | NEW (/role) |
| `Public/Search-GenAIConversation.ps1` | NEW (/history) |
| `Public/Add-GenAIAttachment.ps1` | NEW (/attach) |
| `Public/Export-GenAIConversation.ps1` | NEW (/export) |
| `Public/Save-GenAIConversation.ps1` + `Public/Import-GenAIConversation.ps1` | MOD (role persistence) |
| `Public/Start-GenAIChat.ps1` | MOD (project-context init) |
| `Roles/ops-analyst.md`, `Roles/ps-engineer.md` | NEW (ship) |
| `CLAUDE.md` | MOD (commands, Roles\ in deploy boundary, architecture) |
| tests | NEW: SystemPrompt, Roles, ProjectContext, Attachment, Transcript/Export, History; MOD: ChatTurn (inject/attach), ClaudeTurn (system), Save/Import (role) |

## Testing strategy

All file I/O against TestDrive; gateway always mocked. Key matrices: composition order +
empties; role parse (frontmatter present/absent, user-over-builtin precedence, missing role
error); chat-turn system injection (message[0] role=system; absent when empty; flat array
preserved); attachment lifecycle (consume on success, KEPT on failure, cleared after, size
refusal); project-context (global+local/either/neither, cap); transcript golden (frontmatter
+ sections); history search (bare list, query matching, cap notice); save/load role round-trip
+ missing-role notice.

## Out of scope

Per-role model/temperature; interactive history picker; stdin piping into the REPL; HTML
export; auto-naming; compaction; attachment persistence across /save.

## Acceptance criteria

1. Full CI green; lint baseline 5/0.
2. The standing system prompt reaches HTTP turns as messages[0] (role=system) and the claude
   flatten; absent when no role/context - unit-proven, flat-array invariant intact.
3. Roles: list/activate/clear, user-dir precedence, built-ins ship + parse, save/load
   round-trip - unit-proven.
4. /attach lifecycle incl. failure-retention and the 200KB refusal - unit-proven.
5. POWERGENAI.md loading matrix + cap - unit-proven via path overrides.
6. /history and /export behaviors per design - unit-proven (transcript golden).
7. IL5 invariants untouched; deploy boundary doc gains Roles\.
