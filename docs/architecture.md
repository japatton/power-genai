# PowerGenAI architecture

The component-by-component description of the module: what each piece is, the invariants it
carries, and - where a design choice looks odd - the defect that forced it. This text lived in
`CLAUDE.md` until 2026-12; it was moved here unchanged so that file could go back to being rules
and a map. `CLAUDE.md` keeps a one-line statement of every invariant that binds; this is where
the reasoning is.

Additions since the move are at the end, under "Added since".

## Components

- `PowerGenAI.psd1` / `PowerGenAI.psm1` — manifest + loader (dot-sources Private then Public; each
  Public file registers its slash command on load; exports Public functions).
- `Private/` — internal helpers: `Invoke-GenAIRestCall` (buffered gateway), `Invoke-GenAIStreamCall`
  + `ConvertFrom-GenAIStreamChunk` (SSE streaming + chunk parser), `Register-GenAISlashCommand`,
  `Get-GenAIDefaultModel`, `Step-GenAILineEditor` (the TUI input row's pure line-editor reducer),
  `Limit-GenAIHistory` (token-aware history trim), `Format-AIResponse` + `Get-GenAILineColor`
  + `Get-GenAIInlineSegment` (markdown colorizer + per-line color + inline spans — code/bold/
  italics(`emphasis`)/links(`link`)/glyphs — shared with streaming), `Get-GenAIHistoryPath` +
  `Import-GenAIInputHistory` + `Save-GenAIInputHistory` (on-disk input history),
  `Protect-GenAISensitiveText` + `ConvertTo-GenAITriagePrompt` + `ConvertTo-GenAITextPrompt` (secret
  redaction + triage/text prompt builders), `Get-GenAIActionFunction` (AST-resolve a command's backing function, for /man),
  `Test-GenAIFeatureBody` (parse+validate generated features), `Get-GenAICommonPrefix` (Tab LCP),
  `Show-GenAIBanner` + `Format-GenAIBanner` + `Test-GenAIColorSupported` (static colourized startup
  banner with the [~_~] mascot; 4-bit ANSI via `[char]27`, plain-text fallback),
  `ConvertFrom-GenAISkillFile` + `Get-GenAISkillContext` + `Get-GenAISkillPrompt` + `Import-GenAISkill`
  (SKILL.md skills: parse frontmatter+body, gather allowlisted read-only context, compose the prompt,
  register each skill as a 'Prompt' slash command),
  `Get-GenAIConversationPath` (legacy conversations dir, read by the startup migration),
  `Format-GenAITokenUsage` (token-usage line).
  `Test-GenAIJsonModeSupport` + `Get-GenAIFastModel` + `Get-GenAIFeatureCritique` +
  `Get-GenAIGatewayErrorHint` + `Get-GenAIDiffPreview` (the /buildfeature v2 helpers: cached
  response_format probe, $env:GENAI_FAST_MODEL critique model, advisory fast-model review,
  STARK error classifier, overwrite diff).
  `Test-GenAIScriptAnalyzerAvailable` + `Get-GenAIScriptAnalyzerIssues` (the /buildfeature
  guardrails PSScriptAnalyzer gate: Error-severity-only, static (parses, never executes), and
  always optional - skips cleanly when PSScriptAnalyzer isn't installed, which it never is on
  IL5, and never throws out of `Test-GenAIFeatureBody`, which is the only caller).
  Themes (semantic-role color model): colorizers/chrome/banner emit a ROLE (`heading`, `code`,
  `glyph-ok`, `header-title`, `notice-warn`, `panel-bg`, ...) and the active theme maps role->RGB;
  the TUI header panel + session sidebar render a deep-teal `panel-bg` background (truecolor,
  degrading to neutral on non-truecolor).
  `Get-GenAIThemeRegistry` (built-in themes default/mono/high-contrast/nord/solarized-dark) +
  `Resolve-GenAITheme` (name -> theme, missing roles inherit from default) + `Get-GenAIThemeColorMap`
  (role -> SGR string; truecolor 24-bit when capable, else `ConvertTo-GenAINearest16`) +
  `Get-GenAIThemeConsoleColor` (role -> ConsoleColor name for Write-Host paths). User themes live in
  `%APPDATA%\PowerGenAI\Themes\*.json`. Selected by `/theme` / `$POWERGENAI_THEME`.
  Sessions/workspaces: `Get-GenAISessionPath` (registry dir, mirrors `Get-GenAIConversationPath`;
  accepts `-Root` for tests) + `ConvertTo-GenAISessionSafeName` (name -> filesystem-safe dir) +
  `Resolve-GenAISafeNamePath` (**the** by-name resolution point: `<root>\<safe><suffix>`, falling back
  to the pre-Unicode ASCII spelling when only that exists on disk). Both sanitizers
  (`ConvertTo-GenAISessionSafeName`/`ConvertTo-GenAITaskSafeName`) keep **Unicode** letters/digits
  (`[^\p{L}\p{N}_-]` -> `-`), so all-ASCII names are byte-identical to the old ASCII-only rule and
  `-Legacy` reproduces that rule for the fallback; every by-name read AND write (sessions, tasks,
  audit log, checkpoints, memory files, the memory workspace dir) goes through
  `Resolve-GenAISafeNamePath` - writing the new spelling beside a legacy directory would FORK the
  record. Enumeration paths read directories as-found and need no fallback. Then
  `New-GenAISessionRecord` (build the record `@{ Name; WorkingDir; Created; LastUsed; Pinned; Model;
  Role; Provider; Messages }`) + `Save-GenAISession`/`Import-GenAISession` (persist/load one record
  as `session.json`) + `Get-GenAISessionList` (all records, sorted Pinned desc then LastUsed desc) +
  `Set-GenAISessionState` (apply a record to the live `$script:*` session state). Pure where possible;
  IO touches only the Sessions registry.
  Session UI helpers: `Format-GenAISessionPicker` + `Show-GenAISessionPicker` (launch picker: pure
  render/reduce + thin shell) + `Format-GenAISessionSidebar` + `Get-GenAITuiSessionItems` +
  `Get-GenAITuiContentWidth` (TUI session sidebar render + item list + chat-column width).
  Migration: `Invoke-GenAIConversationMigration` + `ConvertTo-GenAISessionRecordFromConversation`
  (one-time, idempotent conversations->sessions import at startup).
  Header battery: `Format-GenAIBattery` (pure formatter: level color + charging bolt) +
  `Get-GenAIBatteryStatus` (probe the combined battery level/charging state).
  Memory (wiki-style markdown facts): `Get-GenAIMemoryPath` + `Resolve-GenAIMemoryScope` (store dirs
  + type-driven scope: user/feedback->global, project/reference->workspace) +
  `ConvertFrom-GenAIMemoryFile`/`ConvertTo-GenAIMemoryFile` (frontmatter+body parse/render, validated
  `type` and `source`; scalar frontmatter fields are newline-flattened so a value can't forge a
  sibling key) + `Save-GenAIMemory`/`Import-GenAIMemory`/`Get-GenAIMemoryList` (store IO) +
  `Resolve-GenAIMemoryFilePath` (**the** one place a memory's `(name, scope)` becomes a file path -
  `Get-GenAIMemoryPath` + `Resolve-GenAISafeNamePath -Suffix '.md'`) + `Get-GenAIMemoryOccupant`
  (reads the fact already sitting at that path; `$null` when vacant, and a synthetic
  `Source = 'human'`/`Unreadable` record when the file is there but won't parse - `Get-GenAIMemoryList`
  skips malformed files, so without that an unreadable file would look vacant and be overwritten).
  **Every** write AND every guard that decides whether a write is allowed resolves through
  `Resolve-GenAIMemoryFilePath`, so the file a guard inspected is provably the file the write lands
  on. A guard that instead compares names in memory CANNOT be correct here: the write path is not a
  pure function of the name (`Resolve-GenAISafeNamePath`'s legacy-ASCII fallback is
  filesystem-dependent, so an accented name can resolve onto `caf-notes.md`), and three separate
  defects came from a guard reasoning in one namespace while the write reasoned in another +
  `Format-GenAIMemoryIndex` (the 8000-char capped index) +
  `Import-GenAIMemoryStore` (parses once into `$script:GenAIMemory`/`$script:GenAIMemoryIndex` at
  module load). **Every** cache-invalidation point must re-run it: each write path, `/reload`
  (hand edits), and `Switch-GenAISessionTo` (re-keys the index to the new workspace - otherwise the
  prompt silently carries the PREVIOUS workspace's facts while `/memory list` shows the new ones).
  The index is the SECOND part of
  `Get-GenAISystemPrompt` (project context -> memory -> recall -> role). Every memory carries
  `source: human|distilled`; `/remember` only ever writes `human`, and refuses to overwrite a
  different fact that shares its derived six-word name - guard 2 refuses if EITHER the occupant of
  its resolved write path or a stored `name:` in the target scope holds different text (the union of
  two conservative checks; the stored-name scan alone missed the legacy-fallback file, the occupant
  alone would miss a hand-edited `name:` whose slug differs, and a refusal only costs one retry).
  Recall (Sub-project B): `Get-GenAIMemoryTokenSet` (the SHARED tokenizer - used for both turn text
  and `/remember`'s derived triggers, so a derived trigger is always matchable) + `Get-GenAIMemoryTriggerWord`
  + `Get-GenAIMemoryScore` (fieldWeight triggers 3 / name+description 2 / body 1, times sourceWeight
  user 2 / assistant 1; a word counts ONCE at its highest field and the user weight wins over summing)
  + `Select-GenAIRecalledMemory` (threshold 6, K 3, BODY-char cap, drops whole SCORED facts, ties by
  name; a `-Force`d fact is added unconditionally even when oversized)
  + `Format-GenAIRecalledMemory` (block + one non-recursive `[[wikilink]]` hop as index lines only;
  its `-CapChars` is the hard cap on the WHOLE rendered block, and truncate-with-marker is the last
  resort for a forced fact that cannot fit at all) + `Get-GenAIRecalledMemoryHeader`/
  `Get-GenAIRecalledMemoryOverhead` (the single header literal + the structural reservation)
  + `Update-GenAIRecallBlock` (per-turn, sets `$script:GenAIRecalledBlock`/`GenAIRecalledNames`).
  **The 6000-char cap has ONE owner:** `Update-GenAIRecallBlock` reserves the render structure
  (`Get-GenAIRecalledMemoryOverhead` = header length + the K longest names) out of `Select`'s body
  budget, so `Format`'s 6000 is the true final cap and a scored fact reaches the prompt whole or not
  at all. Handing both the same 6000 double-counts ~150 chars and truncates the last fact mid-fact.
  The recalled block is the THIRD part of `Get-GenAISystemPrompt` (project context -> index -> recall
  -> role). It is module state, NOT a parameter, on purpose: `Invoke-GenAIClaudeTurn` composes its own
  prompt inside `Invoke-GenAIChatTurn`, so state makes recall reach both providers without either call
  site knowing - a parameter would have to be threaded through both and would silently break on one.
  **Collection-return convention:** the memory helpers use plain `return @(...)` and EVERY call site
  wraps in `@()`; `Private/GenAIGitIgnore.ps1:62` instead uses the leading-comma idiom (`return ,$a`)
  with unwrapped call sites. Don't mix them - a leading-comma return read through `@()` yields
  `Count = 1`.
  Distillation (Sub-project C, the memory feature's FIRST AI call): `Add-GenAIMemoryAuditRecord`
  (append-only `Logs\memory-audit.jsonl`; never throws) + `ConvertTo-GenAIDistillPrompt` (last 20
  messages, `Protect-GenAISensitiveText`-redacted, index included for cheap dedupe; deliberately
  never mentions a `source` field) + `ConvertFrom-GenAIDistillResponse` (strict validation, caps at 5,
  re-derives the name through the safe-name path, DISCARDS any model-supplied `source`, rejects a
  non-array `candidates` as malformed rather than reporting zero, and drops a name with no
  `[\p{L}\p{N}]` - `ConvertTo-GenAISessionSafeName` turns `!!!`/`###`/`-` into the literal `session`,
  so every degenerate candidate would collide on one slug) +
  `Resolve-GenAIDistillTarget` (**the single write-coordinate resolver** - it returns
  `Name`/`Type`/`Scope` alongside `Disposition`, and the orchestrator uses them VERBATIM for the
  prompt, the `Save-GenAIMemory` call, and the audit. Re-deriving any of them at the call site is
  what let the guard and the write disagree: it scores via B's `Get-GenAIMemoryScore` at threshold
  12 - stricter than recall's 6 because a false dedupe match either silently discards a real
  candidate or overwrites the wrong memory - but `Save-GenAIMemory` writes by NAME, so whatever
  already OCCUPIES the resolved write path gets clobbered whatever the scorer concluded. A second,
  scope-qualified check therefore follows the score check, mirroring `New-GenAIMemory`'s guard 2:
  occupied by `human` -> `discard`, by `distilled` -> `update`. That occupant arrives as the
  `-CollisionTarget` **data** parameter so this stays PURE - the orchestrator resolves the file
  (`Resolve-GenAIMemoryFilePath`) and reads it (`Get-GenAIMemoryOccupant`) in **two passes**: pass 1
  yields the write coordinates, then the occupant of those coordinates is fed to pass 2. Comparing
  names in memory - stored or sanitized - cannot substitute, because it cannot see the legacy-name
  fallback. The gate is ONE-WAY (`new`->`update`/`discard`, `update`->`discard`, never back into a
  write), and a `human` score match returns immediately so nothing downstream can un-discard it. An
  occupant-driven update keeps the coordinates it was QUERIED with, never the occupant's stored
  `name:` - adopting that would resolve to a different file on a case-sensitive filesystem.
  A THIRD check follows, **discard-only by construction**: an in-memory scan for a non-`distilled`
  record whose sanitized `name:` claims the write name in the same scope, wherever its own file
  happens to be. The occupant check inspects ONE file and so cannot see a human fact stored as
  `name: coffee-preference` inside `notes-a.md`; accepting that overwrites nothing but leaves TWO
  facts under one name, both in `/memory list` and both in the standing index. The scan can only
  VETO - never a write, never an `update`, never a coordinate change - so the coordinates still come
  solely from `Resolve-GenAIMemoryFilePath`, and it skips `distilled` records unconditionally (the
  skip's PRESENCE is what matters, not its position among the two independent filters) so it can
  never veto a legitimate update. `/remember`'s guard 2 keeps exactly this check, so distillation
  must too - but the two are not a strict-superset relationship. Distillation is **stronger** on the
  shared human-fact check (sanitized, case-insensitive name matching, catching `Coffee Preference` vs
  `coffee-preference` where `/remember`'s raw stored-name comparison would not; plus an unconditional
  discard rather than only when the body differs) and deliberately **weaker** for a `distilled`
  claimant living in another file, since that same unconditional skip also lets a non-occupant/
  non-target distilled claimant through unchallenged - a known non-governance residual (no `human`
  fact can reach it, since a human claimant vetoes even a distilled-occupant update). So the accurate
  claim is that distillation's human-fact protection is stronger, not that its guards are a superset.
  A match on a `human` fact, or one with no `Source`, always resolves to `discard`. An `update`
  carries the TARGET's Name/Type/Scope, never the candidate's - taking the candidate's forked a
  second file and left the target intact, and a candidate `type` resolving to the other scope forked
  one file per scope) +
  `Invoke-GenAIMemoryDistill` (one fast-model call through `Invoke-GenAIBuildCall`, per-item `y/N`
  with NO bulk accept, writes `Source = 'distilled'` unconditionally, audits `accepted`/`declined`/
  `discarded`/`error` **against the resolved coordinates** so the log describes the file actually
  written. `discarded` is its OWN literal, never a reuse of `declined`: "the machine refused on the
  human's behalf" must stay distinguishable from "the human said no", and without it an empty run and
  an all-human-duplicates run were indistinguishable, leaving the never-touch-a-human-fact invariant
  unauditable. Both discard routes (score match, write-path collision) are logged with a `detail`
  naming the duplicated fact and the route; candidates the PARSER dropped are NOT (they never reached
  a disposition). A candidate `Body` is never logged, for `discarded` exactly as for `declined` -
  never throws thanks to an outer try/catch backstop around the whole
  function, which also warns visibly and re-runs `Import-GenAIMemoryStore` when a write landed
  before the failure) + `Invoke-GenAIDistillOffer` (the single gate shared by both automatic
  triggers - pre-`/compact` and session close; honours `POWERGENAI_NO_DISTILL`; never throws so exit
  is never blocked, and bounds the model call at 60s via the opt-in `-TimeoutSec` threaded through
  `Invoke-GenAIBuildCall`/`Invoke-GenAIRestCall` - which default to 0 = unbounded, so no other
  caller's behaviour changed. http only; the claude CLI shell-out has no timeout to give).
  History (Sub-project D): `Initialize-GenAIMemoryRepo` (idempotent git-init of the memory ROOT - ONE
  repo covers global/ and workspaces/, because a per-scope repo would fragment an undo that spans a
  scope move into two separate histories; writes a `.gitignore` for the recall-stats sidecar, which
  is belt-and-braces for a human running real `git add -A` in the store - the actual exclusion
  mechanism is `Save-GenAIMemoryHistoryPoint` only ever staging `*.md`) + `Save-GenAIMemoryHistoryPoint`
  (**the** commit chokepoint every mutation goes through; SYNCS the index to disk - stages every `*.md`
  that exists, unstages every tracked path that doesn't - rather than staging a caller-supplied path,
  because the store is hand-editable and an unstaged hand edit would be silently reverted by the next
  undo; skips the commit entirely when the resulting tree matches HEAD's, so re-saving identical
  content is a no-op; ~200ms on a 60-fact store; human-initiated paths only, never the per-turn recall
  path; never throws) + `Get-GenAIMemoryHistory` (thin `Get-GenAIGitLog` wrapper - short sha, date,
  subject, plus `IsCheckpoint` from the SHARED `Test-GenAIMemoryUndoCheckpointCommit` predicate
  rather than a fuzzy subject match - one machine-readable marker with one reader, so the listing
  and the resolver cannot drift; `/memory history` tags those rows `[checkpoint]` because undo SKIPS
  them and an unmarked top line reads as undo's target when it is not.
  `Resolve-GenAIMemoryUndoTarget` returns `SkippedCheckpoints` for the same reason: skipping is
  correct, but silently naming a commit other than the top line is the surprise to avoid - backing
  `/memory history`) + `Resolve-GenAIMemoryUndoTarget` (the ONE resolver shared by
  the `/memory undo` confirm prompt and `Restore-GenAIMemoryPrevious`'s own revert, so the commit named
  to the user and the commit reverted are provably the same commit; skips its own checkpoint commits,
  recognized by a machine-readable `[genai-undo-checkpoint]` marker on message line 2, not a fuzzy
  subject match) + `Restore-GenAIMemoryPrevious` (undo: checkpoint-commits a dirty working tree FIRST
  so hand edits and hand-created files are never lost, then restores the parent tree, PRUNEs -
  `Restore-GenAIGitTree` does NOT delete files added since the reverted commit, so without this,
  undoing a creation would leave the new file on disk and in the listing as if nothing happened -
  commits the undo, and re-runs `Import-GenAIMemoryStore`. Failure reporting is asymmetric on purpose:
  once the restore has touched disk, anything wrong afterward (an incomplete prune, a failed undo
  commit, a failed cache refresh) is success-with-a-warning, never `Undone = $false` - the disk change
  is already durable, and telling the user nothing happened when their data may have changed is worse
  than an accurate warning; `Undone = $false` is reserved for paths where nothing on disk changed) +
  `Remove-GenAIGitFile` (new engine helper alongside `Add-GenAIGitFile` in `GenAIGitAdd.ps1`:
  `Add-GenAIGitFile` reads the working file's bytes to stage it and so THROWS on a file that no longer
  exists, which is exactly the case a deletion needs to stage - `Remove-GenAIGitFile` just drops the
  index entry). `ConvertFrom-GenAIGitTree` was fixed to accept an empty tree: its `-Content` was
  `Mandatory`, which PowerShell's parameter binder rejects for an explicit zero-length byte array,
  breaking the all-facts-deleted case.
  Recall stats: `Get-`/`Update-`/`Save-GenAIMemoryRecallStat` over an UN-VERSIONED
  `Memory\.recall-stats.json` (the same file `Initialize-GenAIMemoryRepo`'s `.gitignore` covers).
  **Recall must never write to a memory file** - it runs every turn, and `Save-GenAIMemoryHistoryPoint`
  commits on every content change, so touching a file on the recall path would mean a commit per turn;
  `Update-GenAIMemoryRecallStat` therefore does no IO and the flush happens in the TUI loop's `finally`
  and again just before `/memory list` renders, via `Save-GenAIMemoryRecallStat`. (Contrast C's
  distillation offer, which had to sit at the `^(exit|quit)$` branch instead because an interactive
  prompt must not fire while unwinding from an exception; a silent stat write should.)
  `Format-GenAIMemoryStaleness` (pure; stale = never recalled AND older than 90 days - both, so a
  rarely-used-but-used fact is never flagged; an unparseable `Updated` yields `'?'` and is never
  stale, so a hand-edited date can't make a fact look prunable).
- `Public/` — exported commands; the REPL entry point is `Start-GenAIChat` (static colourized startup
  banner; colorized streaming on by default; Up/Down input history persisted across sessions;
  arrow-key/Home/End editing; opt-in vim keybindings (`/vimode`, `$POWERGENAI_VIMODE`) add
  Normal/Insert/Visual modal editing to the shared `Step-GenAILineEditor` reducer). The banner is
  colour-gated by `Test-GenAIColorSupported` and falls back
  to plain text on hosts without VT support or when `$env:POWERGENAI_NOCOLOR` is set. `/stream` toggles
  streaming; `/model` shows or switches the active model; persistence is via **sessions** (see the
  Sessions / workspaces bullet below); `/retry` regenerates the last reply; `/tokens` toggles
  per-reply token usage; `/role` sets the active persona; `/attach` stages a file for the next
  message; `/export` writes a Markdown transcript; and `/theme` shows or switches the active color
  theme (`$POWERGENAI_THEME` selects at startup).
- Sessions / workspaces: `/session list|new|switch|rename|rm|pin` (Set-GenAISession) over the central
  `%APPDATA%\PowerGenAI\Sessions\<safe-name>\session.json` registry — the sole persistence path. A
  session binds a conversation + settings (model/role/provider) to a user-chosen working directory.
  `/session new <name> [path]` (path defaults to cwd) creates+switches; `/session switch <name>` loads
  another session's history, settings, and working dir; `rename`/`rm`/`pin`/`unpin` manage them; bare
  `/session` lists (Pinned desc, then LastUsed desc; active marked). The active session's working dir
  drives `!`/`/run` (both), `/export`, `/attach`, and per-directory `POWERGENAI.md` — applied via
  `Push-Location`/`Pop-Location`, never persistently `Set-Location`-ing the host. Startup resumes the
  most-recently-used session (or creates a `default` bound to the launch cwd); the active session is
  saved every turn (crash-safe), on `/session switch`, and on exit. A TUI **session sidebar**
  (`Format-GenAISessionSidebar`; Ctrl+S focus, `/session panel` toggle, auto-hidden <50 cols) and a
  launch-time **session picker** (`Show-GenAISessionPicker`; resume/new/quit, recent preselected,
  `POWERGENAI_NO_PICKER` opt-out) round out the epic. Old conversation saves are **migrated into
  sessions at startup** (`Invoke-GenAIConversationMigration`, idempotent — renames
  `conversations\`->`conversations.migrated\`).
- Tasks (orchestrator **sub-project 1**): `/task new|plan|run|list|show|switch|edit|step|pause|resume|done|abandon|rm`
  over the `%APPDATA%\PowerGenAI\Tasks\<safe-name>\task.json` registry (+ append-only
  `task-audit.jsonl`) — a durable, resumable Task model (goal + working dir + verify command +
  ordered steps + status; model/role/provider). Pure data/CRUD — **no code execution**; the verify
  command is **stored, not run**. /task plan and /task run call the model (see below); nothing here ever
  executes code. Active-first then LastUsed-desc listing, mirroring the session store. **At most one task is
  `active` at a time:** any activation — `/task new`, `/task switch` to a non-terminal task, or `/task
  resume` — makes that task the sole `active` one and auto-pauses any other active task (audited
  `auto-paused`, via the `Suspend-GenAIOtherActiveTask` helper called by `Switch-GenAITaskTo`/`resume`);
  switching to a `done`/`abandoned` task only selects it for viewing and leaves the active task alone;
  **terminal (done/abandoned) tasks are view-only until `/task resume`** — `run`/`plan`/`pause`/`verify run`
  refuse on them (with a reopen hint) and `switch` marks the selection `(view-only)`; activations surface
  the auto-paused task by name (`(auto-paused '<name>')`).
  `/task plan` asks the model (via the provider choke point) to decompose the active task's goal (+
  repo tree) into an ordered step list you approve/regenerate/cancel, written to the task's `Steps` —
  **generates plan text, executes nothing** (orchestrator **sub-project 2**).
  `/task run` acts on the active task's next actionable step (first not `done`/`skipped`): it reuses the
  `/apply` pipeline against the task's `WorkingDir`/`Model` (generate → critique → PS-syntax gate → diff →
  human-gated write, each written file announced per-file via `Format-GenAIWriteAnnounce` (`Update(path) · N
  lines`) → mark the step `done`/`skipped`/`pending`/`failed` → optional per-step commit), then
  stops — **executing nothing** (the `VerifyCommand` stays inert until sub-project 4; orchestrator
  **sub-project 3**).
  Post-creation editing (store-only, terminal-guarded, audited): `/task edit goal <text>|verify <command>`
  mutates the active task (audits `edit-goal`/`edit-verify`; editing verify REVOKES that task's
  `$script:genAIVerifyConfirmedTasks` entry so gate 3 re-confirms — TIGHTENS, never loosens); `/task step
  add <desc>|rm <n>|skip <n>|done <n>|reset <n>` hand-edits the step list (1-based `<n>` → 0-based `Index`;
  `rm` confirms + renumbers Indexes densely; audits `step-added`/`step-removed`/`step-edited`). `/task rm`
  also revokes the removed task's verify-confirm entry. At startup the TUI loop prints a one-line resume
  nudge (`Format-GenAITaskResumeNudge`, role `notice-dim`) for the MRU non-terminal task — informational,
  NO activation; a bare `/task resume` with no active task then reattaches that same MRU non-terminal
  task through the normal resume flow (single-active + auto-pause note), so the nudge works cold.
  `/task verify` (sub-project 4, **approved auto-verify**) RUNS the human-fixed `VerifyCommand` in an
  isolated child pwsh — the first executing capability — behind three gates (`$POWERGENAI_ENABLE_VERIFY`
  off-by-default + per-task `VerifyEnabled` via `/task verify enable` + a per-task typed `run`
  confirm), fully audited; on failure it drives a capped (default 3, `$POWERGENAI_VERIFY_MAX_ROUNDS`)
  gated auto-iterate loop (AI drafts a code fix from the redacted failure output → your `y` →
  re-verify). `/task run` runs verify automatically after a step apply when enabled. The AI never
  authors or runs the command; only `$task.VerifyCommand` is ever executed. Ships to IL5 with the
  flag unset.
  `/task run all` (or `/task run <n>`) is **guided autopilot** (sub-project 5): it auto-advances through
  pending steps — gating **every** apply and the verify confirm exactly as one-step `/task run` — printing
  per-step progress, and **stops at the first snag** (a `failed` step or a declined diff); re-running resumes
  from the durable step store. It auto-advances but **auto-approves nothing** (writes stay human-gated) and
  adds no new execution. Completes the orchestrator roadmap (**sub-project 5 of 5**). Step numbering
  is **1-based** across the TUI task panel, `/task show`, and `/task run`.
- Host-triage bundle (Prompt-type, read-only collect -> AI; optional focus hint; secrets redacted):
  `/triage-processes`, `/triage-services`, `/triage-connections`, `/triage-persistence`,
  `/triage-tasks`, `/triage-events`, `/sysinfo`. Utility: `/vet-command` (explain + risk-assess a
  command without running it), `/explain-error` (last error or pasted text), `/summarize-log <path>`,
  `/man <cmd>` (print a command's CBH).
- Claude-Code-parity commands (see `docs/claude-code-parity.md`): `/usage`+`/cost` (session token
  ledger via the `Add-GenAISessionUsage` accumulator + `Get-GenAIUsage`), `/doctor` (offline env
  health check), `/rewind [n]` (undo recent exchanges),
  `/init` (scaffold a `POWERGENAI.md`), and `/context` with no arg (context-window meter via
  `Get-GenAIContextMeter`). `/help` is grouped by capability (`Get-GenAIHelpCategories` taxonomy
  rendered by `Format-GenAIHelpText`; a `Docs.HelpCoverage` guard keeps every Public command
  categorized), and `/welcome` (plus a once-per-box first-run `.welcomed` overview,
  `POWERGENAI_NO_WELCOME` opt-out) shows a condensed capability intro via `Format-GenAIWelcomeText`.
  Headless: `Start-GenAIChat -Prompt <text> -OutputFormat text|markdown|json`
  runs one turn through `Invoke-GenAIHeadlessChat` (no banner/TUI/REPL).
- Memory: `/remember` (New-GenAIMemory) writes one human-authored fact; `/memory` (Set-GenAIMemory)
  lists/shows/searches/removes/promotes them, surfacing `source` so distilled facts stay visibly
  distinct. Data lives under the app-data root (`Memory\global\`, `Memory\workspaces\<safe>\`), not
  in the repo. Spec: `docs/superpowers/specs/2026-07-25-memory-store-design.md`.
- Distillation: `/memory distill` (Set-GenAIMemory) proposes memories from the conversation, gated
  per item and audited. Also offered BEFORE `/compact` replaces the history (compaction summarizes
  detail away, so distilling afterward would read a lossy transcript) and at the `^(exit|quit)$`
  branch of the TUI loop. This is an AI call, but adds NO execution capability - nothing generated is
  ever run, only written to a memory file after a human `y`. Ships enabled on IL5 by maintainer
  decision. Spec: `docs/superpowers/specs/2026-07-26-memory-distill-design.md`.
- Recall: `/recall [name|clear]` (Invoke-GenAIRecall) force-injects one fact into the next turn
  regardless of score, one-shot like `/attach` (`clear` empties the queue; bare lists it). It is what
  makes the scorer's lexical imprecision acceptable. The per-turn scorer reads the **typed** message
  only - `Invoke-GenAIChatTurn` passes `$UserInput`, NOT `$effectiveInput`, so a 200KB `/attach`
  payload (~470 distinct tokens) cannot drown the intent signal; the attachment still reaches the
  model, only the scorer ignores it. `Switch-GenAISessionTo` clears `GenAIRecalledBlock`/
  `GenAIRecalledNames`/`genAIRecallForced` beside the index re-key (same workspace-scoping reason).
  Spec: `docs/superpowers/specs/2026-07-25-memory-recall-design.md`.
- Memory history: `/memory history [n]` and `/memory undo` (Set-GenAIMemory) sit atop a git repository
  at the memory store root, written entirely by PowerGenAI's own in-repo pure-PowerShell git engine -
  no `git` binary, so it's IL5-safe - yet the result is ordinary git, readable and recoverable with the
  real `git` binary if one happens to be present. Every write, removal, and scope move commits through
  one chokepoint; `undo` reverts the most recent commit behind a confirm and is itself committed, so
  undo-of-undo works. Adds NO execution capability and no new dependency - the engine only reads and
  writes files. `POWERGENAI_NO_MEMORY_GIT` disables committing (undo then refuses outright).
  Spec: `docs/superpowers/specs/2026-07-27-memory-history-d-design.md`.
- Editor affordances in the TUI line: `/` opens the slash-command dropdown and `@` opens a
  filesystem path dropdown (`Get-GenAITuiCompletionState` chooses command vs `Get-GenAITuiPathComplete`;
  accept/navigate handled by the `Autocomplete` state). Ctrl+R is reverse-incremental input-history
  search (`Get-GenAIReverseSearchMatch` + the `ReverseSearch` state), and a line starting with `#`
  is remembered as standing context.
- Skills (Claude-Code-style prompt packs): `SKILL.md` files (frontmatter `name`/`description`/optional
  `context` + an instruction body) under `Skills\<name>\SKILL.md` (built-in) and
  `%APPDATA%\PowerGenAI\Skills\` (user). `Import-GenAISkill` auto-registers each as a `/<name>` Prompt
  command (sent prompt = body + allowlisted read-only `context` + user input, secrets redacted); `/skills`
  lists them. Built-ins: `/code-review`, `/commit-msg` (staged diff), `/readme` (repo tree),
  `/oneshot-script` (plain-language -> one complete runnable script; encodes the generation rules
  validated by the script gauntlet - automatic variables, UTC, the 1024 ladder, parse-don't-cast,
  `-Include`/`-Recurse`, `-File`, one-element-per-line, case sensitivity, version sorting, ties). Re-loaded by
  `/reload`. A skill never runs arbitrary commands - `context` is a fixed safe allowlist
  (`git-diff-staged`/`git-diff`/`git-status`/`repo-tree`/`none`).
- Dispatcher: `Start-GenAIChat` routes `!` / `/run` to local PowerShell; `/cmd` to the registry
  lookup; anything else to the gateway — streamed token-by-token, with a buffered fallback, and the
  outbound history bounded by `Limit-GenAIHistory`.
- TUI (sole interactive UI; PowerShell 7.6 + a real console): the UI mode is resolved by
  `Get-GenAITuiMode` into Full (alt-screen) / Safe (no alt-screen — the default on pwsh 7.6.x, dodging
  the ConPTY-skew crash) / Unsupported; `POWERGENAI_FORCE_TUI` forces Full, `POWERGENAI_NOCOLOR` (or a
  redirected / no-RawUI / native-compile-fail host) resolves to Unsupported, which prints a guidance
  notice (`Show-GenAITuiUnavailableNotice`) and exits — use headless (`Start-GenAIChat -Prompt`) there.
  The screen interface has a persistent
  header, owned 5000-line scrollback (word-boundary wrapped; PgUp/PgDn, Ctrl+Home/End, wheel), mouse drag-selection
  (Ctrl+C copies; Shift+drag = Windows Terminal native selection of visible text), pinned
  input row reusing `Step-GenAILineEditor` and `/copy`. The bottom region is one geometry source,
  `Get-GenAITuiBottomLayout` (+ `Get-GenAITuiStatusRow`) - consumed by the frame, the mouse mapping,
  the scroll clamps, and every spinner row - rendering a rounded input box that wraps across up to 5
  rows above a session/model/git/task footer strip (`Format-GenAIFooter`), with replies opening on a
  bullet line; it degrades to the classic single-row input (status at H-1) when `Height<15` or
  `Width<40`. A column-split **session sidebar**
  (`Format-GenAISessionSidebar` + `Get-GenAITuiSessionItems`; Ctrl+S focus, `/session panel` toggle;
  `Get-GenAITuiContentWidth` reserves the chat column, auto-hidden <50 cols) lists sessions beside
  the chat; a **task panel** shares that column - an interactive cockpit (`Ctrl+T` cycles show->focus,
  then `Up`/`Down` select a step, `Enter` runs the next actionable step, `s`/`r` skip/reset the
  selected step, `Esc` backs out; `Ctrl+S` sessions; live during `/task run`; `/task panel` toggles)
  whose keys all dispatch the SAME gated `/task` command via reducer effects `TaskRun`/`TaskStep`, via
  `Format-GenAITaskSidebar` + `Get-GenAITuiTaskSnapshot` + a `$State.SidebarMode` dispatch. Engine: pure state machine
  (`Convert-GenAITuiEvent` -> `Update-GenAITuiState` -> `Get-GenAITuiFrame` ->
  `Get-GenAITuiRowDiff`) over thin CI-untested native/render layers
  (`Initialize-GenAITuiInput` embedded C#, `Invoke-GenAITuiRender`, `Enter/Exit-GenAITui`,
  `Invoke-GenAITuiModal` shell-out retained (dormant) for future shell-out-only commands; /buildfeature and `/task` (the latter so `/task run all`'s per-step progress + diffs stream live rather than buffering until return) now stream fully in-TUI - they run uncaptured and emit via `Write-GenAIOutput` (the dual-mode sink: TUI buffer when active, Write-Host otherwise) with a generation spinner and inline `Read-GenAIPrompt` prompts). The AI turn runs
  through `Invoke-GenAIChatTurn` + `ConvertTo-GenAIStreamLine`. Phase 2: command output keeps its colors via InformationRecord recovery (`ConvertTo-GenAITuiCapturedLine`), the header is live (model/STREAM/JSON badges + last-turn timing via `Update-GenAITuiHeader`, plus a live combined **battery %** — `Format-GenAIBattery` + `Get-GenAIBatteryStatus`, charging bolt, color by level, ~30s throttled probe), and prompts render inline (`InputPrompt`). Phase 3: streamed lines render incrementally; a braille spinner (Start-GenAISpinner ThreadJob, stop-before-render) cycling activity verbs + elapsed seconds (Get-GenAIActivityStatus) covers the dead air; the header wordmark shimmers once at entry (Get-GenAIGradientText); the [~_~] robot renders as a sixel in a reserved header region (ConvertTo-GenAISixel + Get-GenAITuiLogo, no asset file; POWERGENAI_NOSIXEL opt-out); drag auto-scroll on idle ticks; all gated by Get-GenAITerminalCapability (POWERGENAI_NOANIM). Esc interrupts a STREAMING turn (cooperative/sentinel-based): `Test-GenAITuiInterrupt` polls the native reader between stream reads (queuing non-Esc events to `PendingEvents` so type-ahead survives), threaded as `-ShouldStop` into both transports (`Invoke-GenAIStreamCall` aborts the HttpWebRequest, signaling via the `$script:genAIStreamInterrupted` side channel; `Invoke-GenAIClaudeStreamProcess` kills the child, returning `Interrupted=$true`) — read differently at the two turn consumers, handled in-band (NEVER as an exception, so the buffered-fallback catch/stale-session retry are bypassed), keeping the partial with a `[reply interrupted by user]` history marker (`Complete-GenAIInterruptedTurn`); `$script:genAILastTurnInterrupted` drives the loop's dim notice; the `esc stops` spinner hint (`Start-GenAISpinner -Hint`) shows only when `$script:genAIStreamEnabled` (never lies).
- Providers: `Get-GenAIProviderRegistry`/`Resolve-GenAIProvider`/`Get-GenAIProviderRequest`
  (stark default; ollama `http://localhost:11434` `/v1/*`; openwebui `POWERGENAI_OPENWEBUI_URL`
  `/api/*` + key; claude = `claude -p` shell-out via `Invoke-GenAIClaudeTurn` — session-threaded
  `--resume`, stdin prompts, pure-chat safety flags `--tools ""`/`--disallowedTools mcp__*`/
  `--safe-mode`, streams via `--output-format stream-json` when /stream is on, buffered otherwise). `/provider` switches; `POWERGENAI_PROVIDER` sets startup; header
  shows `provider:model` when not stark; /buildfeature requires an http provider.
- Personas & context: `/role` (Roles\*.md built-ins ops-analyst/ps-engineer + %APPDATA% user
  roles; body = system prompt) and `POWERGENAI.md` (global %APPDATA% + per-directory) compose
  into a STANDING system prompt prepended to outbound turns (`Get-GenAISystemPrompt`) - never
  trimmed, never in history; /context still appends history system turns. QoL: `/attach`
  (one-shot file with the next message, 200KB cap, kept on failed turns),
  `/export [path|clip]` (Markdown transcript), `/compact` (summarize older turns, keeping the recent ones).

## Added since

- Dispatch: `Get-GenAIDispatchRoute` (pure) is the one place an input line is classified -
  Empty/Note/Native/Exit/Help/Interactive/Modal/Prompt/Action/Unknown/Chat - shared by the TUI
  loop and headless. `Invoke-GenAIPromptCommand` runs a Prompt-type command's action and reports
  `Prompt`/`Notices`/`Failed`/`Message`; it exists because the loop used to catch a throwing
  command into an empty list, so a broken command looked exactly like one that produced nothing.
  `Get-GenAIInteractiveCommandName` is the single list of commands that prompt as they run.
- Headless (`Invoke-GenAIHeadlessChat`): reports WHY a turn failed (error record for text/
  markdown, an `error` field for json), runs Prompt-type slash commands only, and takes piped
  input as an attachment through the existing `/attach` plumbing so the recall scorer still
  reads only the typed prompt. Action commands are refused: headless input may come from a
  script, possibly derived from model output, and running one would route around "a human typed
  this".
- Chat retry: the buffered path in `Invoke-GenAIChatTurn` retries ONCE on 429/502/503, honouring
  `Retry-After` (capped at 30s by `Get-GenAIGatewayErrorHint`) and announcing the wait.
- Paste and multi-line input (`Private/GenAITuiPaste.ps1`): a paste's key events are already
  queued when the first is read, which typing never is. `Read-GenAITuiEventBurst` drains the
  burst, `ConvertTo-GenAITuiPasteEvent` collapses a run of 4+ text keys into one `Paste` event,
  and `Expand-GenAITuiPasteBurst` is the never-throwing seam the loop calls. A paste never sends
  (its trailing line break is dropped). The read after a slow iteration is exempt, because keys
  typed ahead during a turn are also "already queued" and must stay ordinary typing.
  `Get-GenAITuiInputLayout` lays out each logical line; the single-row views show a break as a
  glyph; the history file stores a break as U+2424. `!`/`/run` refuse multi-line input.
  UNVERIFIED on a real console as of 2026-12-09 - covered only with fake event streams.
- Deploy boundary: `Get-GenAIDeployBoundary` (Ship/DevOnly/Runtime) is read by `build.ps1 -Task
  Package`, by `/doctor` (`Test-GenAIDeployBoundary`, under profile flag `EnforceDeployBoundary`),
  and by a drift guard in `tests/Build.Package.Tests.ps1`.
- Git engine, byte arrays: a function that returns a `byte[]` MUST use `return , $bytes`. A bare
  `return $bytes` hands the array to the pipeline, which unrolls it into an `Object[]` one element
  at a time, and every `[byte[]]` parameter it then meets converts it back the same way. The
  values are identical, so every content test passes; only the type and the time change.
  `Get-GenAIGitFileBytesCached` did this with the 2.4 MB pack on every call, cache hits included:
  156 ms to "return" it and 88 ms per parameter binding, which made `Get-GenAIGitStatus` take
  5.9 s on a 691-file repo. Four sites were fixed (the byte cache twice, `Expand-GenAIGitZlib`,
  `Invoke-GenAIGitDelta`, `Format-GenAIGitFramedObject`); `tests/Private.GitByteCache.Tests.ps1`
  asserts the returned TYPE. `$x = if (...) { $bytes } else { $other }` unrolls the same way.
- Git status, unchanged files: `Test-GenAIGitIndexEntryFresh` trusts the index's recorded size and
  mtime for a working file, so an unchanged file is neither read nor hashed. It is git's own
  shortcut with git's own safety rule: an entry whose mtime is not strictly older (in whole
  seconds) than the index file's mtime is "racily clean" and is always compared by content. An
  index written by this engine records no stat data (`Write-GenAIGitIndex` writes zeros), so the
  memory store's repo is always compared by content, as before. Status on this repo: 5.9 s before
  both changes, 0.4 s after.
- Header probes: `Update-GenAITuiHeader -Busy` (a frame drawn in answer to input) reuses a stale
  battery/git probe and sets `$script:genAITuiProbeDeferred`; the loop redraws on its next idle
  tick without `-Busy`, so the probe runs in a pause between keystrokes. A frame that took over
  150 ms sets the paste hold, for the reason the hold exists: keys typed during a slow iteration
  are typing, not a paste.
- History budget: `Get-GenAIHistoryBudget` is the ONE owner of the outbound-conversation budget
  (`-MaxHistoryTokens` > `POWERGENAI_HISTORY_TOKENS` > the provider's `HistoryTokens` > 12000).
  It was a literal 12000 in five places; `/context` carried its own copy and so could disagree
  with the trim. 64000 on the gateway holds the largest `/attach` (200 KB) plus a conversation;
  local providers stay at 12000 because an overrun Ollama context is truncated silently from the
  front, which loses the system prompt. `Get-GenAIHistoryTrimNotice` (pure) speaks on the first
  trimmed turn and whenever a turn newly drops an attached file, and recognises a replaced
  history by the identity of its first message, so none of the ten sites that replace
  `$script:genAIChatHistory` has to reset anything. `Limit-GenAIHistory` never leaves an orphaned
  assistant reply at the head of the kept run. There is still no automatic compaction: that
  would be a model call nobody asked for.
- System message: `Get-GenAIOutboundSystemPrompt` = `Get-GenAIBasePrompt` + the standing prompt
  (`Get-GenAISystemPrompt`, whose meaning and `''` contract are unchanged). The base states the
  date (never the time, so it is stable all day), the shell and platform, that the model cannot
  run or read anything itself, and - interactive sessions only - how replies are displayed. It
  carries no path, user name or machine name; a test asserts that.
- Recalled facts and prompt caching - NOT changed, deliberately. The recalled block changes every
  turn and sits inside the system message, in front of the whole conversation, so a provider that
  caches a repeated prefix can reuse nothing past it. Moving it later INSIDE the system message
  would gain only the role text: the conversation still follows. The placement that would help -
  a late message after the history - changes what the model is shown, cannot be tried against the
  gateway from a dev box, and is pointless if the gateway does not cache at all. `/usage` now
  prints `prompt_tokens_details.cached_tokens` when the provider reports it
  (`Get-GenAIUsageCachedToken`); decide this once a real session has shown that number.
- Streaming, the unfinished line: `Get-GenAIStreamPartialLine` (pure) turns the reducer's `Buf`
  into a display line, or `$null` for whitespace, a possible table row or delimiter, a fence, or
  while a table is buffered - those are still drawn whole. `Invoke-GenAIChatTurn -OnPartial`
  receives it after every chunk; finished lines still arrive through `-OnLine`.
  `Update-GenAITuiStreamTail` is the state transform both loop callbacks call (append / replace
  in place / take down), tracking the provisional line by object identity so it can never replace
  a line something else appended; `Set-GenAITuiTailLine` maintains the wrap cache, scroll offset
  and selection the way `Add-GenAITuiLine` does. Partial draws are capped at ~30 a second.
  UNVERIFIED on a real console as of 2026-12-10: the state transforms and the frame are tested,
  the loop that draws them is not.
- Tests import the module once: `Import-PowerGenAIForTest` snapshots the module's script-scope
  variables after the first import and restores them for every later test file
  (`Restore-PowerGenAITestState`), instead of `Import-Module -Force` 233 times. The copy is one
  level deep. `POWERGENAI_TEST_FRESH_IMPORT=1` restores the old behaviour for bisecting, and
  `build.ps1 -Task Test` prints what module set-up cost.
- The default provider has one reader, `Get-GenAIDefaultProvider`, and session activation asks it.
  Start-up used to read `POWERGENAI_PROVIDER` itself and then activate a session;
  `Switch-GenAISessionTo` set the provider to the gateway for any session with none stored, so on
  a first launch the banner named the provider from the variable and the first message went to
  the gateway and failed for want of a key. Headless never activates a session, which is why the
  variable looked fine in every scripted check. A stored provider still wins, and the previous
  session's provider still never carries over - the fallback is the variable, then the gateway.
  Found on 2026-12-11 by the first interactive run on a clean Windows profile; no test had ever
  set the variable and then activated a session.
