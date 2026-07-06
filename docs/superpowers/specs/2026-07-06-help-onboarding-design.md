# Discoverability & onboarding: categorized /help + first-run overview — Design

**Date:** 2026-07-06
**Status:** Approved (brainstorm). Next: implementation plan (writing-plans).
**Branch:** `feature/help-onboarding` (off `main`).

## Context

Sub-project 2 of the "polish the experience" initiative ([[experience-polish-roadmap]]). Today `/help`
(handled inline at `Invoke-GenAITuiLoop.ps1:174`) is a **flat, alphabetical dump of all ~46 commands** —
a wall with no sense of what the tool can *do* — and first-run is a single line (`'Welcome. Type a message,
/help for commands.'`). This pass groups `/help` by capability and adds a first-run **static capability
overview** (replayable via `/welcome`).

## Decisions (from brainstorming)

- **Both** halves: a categorized `/help` **and** a first-run onboarding overview that leans on it.
- Onboarding is a **static capability overview** (no interactive tour — reuses the help rendering, adds no
  new input/modal machinery).
- Replay command is **`/welcome`**. First-run detection is a **`.welcomed` marker file** +
  `POWERGENAI_NO_WELCOME` opt-out. **`/help` stays full** (all commands, grouped); `/welcome` is the
  condensed category overview.
- Taxonomy lives in **one central ordered map** (not a `-Category` tag on each of the 46 registrations):
  grouping is about presentation order/wording, best tuned in one readable place; a coverage test prevents
  drift.

## Goals

- `/help` renders commands grouped by capability, in a deliberate order, scannable at a glance.
- First launch shows a short "here's what this tool can do" overview once; `/welcome` replays it.
- No command can silently vanish from `/help` (coverage-guarded).
- Pure, unit-tested formatters; read-only; no execution, no AI calls, no new gates.

## Non-goals

- No interactive/step-through tour. No in-context/contextual hints (a later pass). No per-command help
  change (`/man <cmd>` already deep-dives). No change to what any command does.

## Architecture

### New (pure / testable)

- **`Get-GenAIHelpCategories`** (pure) — the single source of grouping: an **ordered** array of
  `@{ Title; Blurb; Commands = @(<names>) }`. `Blurb` is a one-line "what this group does." Ordered for
  presentation. This is data, not logic — easy to reorder/reword.
- **`Format-GenAIHelpText`** (pure) — `-Categories <taxonomy> -Registry <name->info map>` → grouped,
  role-tagged lines (`@{ Text; Color }`): a `header-title` category heading, then each `  /cmd  <desc>`
  (`desc` pulled from the live registry). Commands present in the registry but **not** in any category fall
  into a trailing **"Other"** group (drift-safe — built-in/user skills and any new command still appear).
- **`Format-GenAIWelcomeText`** (pure) — `-Categories <taxonomy>` → the condensed overview lines: a short
  welcome header, each category's **Title + Blurb** (not every command), and a "try this" footer
  (e.g. `Type a message to chat · /task new · /git status · /help for everything`). Reuses the taxonomy.

### The taxonomy (proposed; finalized in the plan)

Ordered categories, each with a Blurb and its command names:
- **Chat & replies** — `stream, retry, rewind, compact, tokens, copy, export, clear, usage, cost`
- **Sessions & context** — `session, role, context, attach, init`
- **Models & providers** — `model, models, provider`
- **Git, checkpoints & code** — `git, checkpoint, apply`
- **Tasks (orchestrator)** — `task`
- **Host triage** — `triage-processes, triage-services, triage-connections, triage-persistence,
  triage-tasks, triage-events, sysinfo, explain-error, summarize-log, vet-command`
- **Utilities** — `man, run, ping, analyze-pdfs, getfilecontent, screenshot, review, research, doctor`
- **Look & feel** — `theme, vimode`
- **Extending & skills** — `skills, code-review, commit-msg, readme, buildfeature, reload`
- **Help & onboarding** — `welcome`

`/help`, `/exit`, `/quit`, and `!<cmd>` (native) are **special-cased, non-registry** commands handled
inline in the loop — they are NOT in `$script:GenAISlashCommands`. They stay in a one-line header **above**
the categories (as today: `/help ? · /exit /quit · !<cmd> native  (Tab completes)`), so the taxonomy does
not list them; only the registered `/welcome` goes in the Help & onboarding category.

The built-in skills (`code-review`/`commit-msg`/`readme`) are listed for nice display but are registered via
`SKILL.md`, not `Public/`; user skills are dynamic → they land in **"Other"** at runtime, which is expected.

### New command

- **`/welcome`** (registered, `Type='Action'`) — renders `Format-GenAIWelcomeText` via `Write-GenAIOutput`.

### First-run trigger

- Marker file `%APPDATA%\PowerGenAI\.welcomed`. At startup (in `Invoke-GenAITuiLoop`/`Start-GenAIChat`
  init), if the marker is **absent** and `$env:POWERGENAI_NO_WELCOME` is unset → render the overview
  (`Add-GenAITuiLine`) after the banner, then **write the marker** (idempotent — like the conversation
  migration). Two tiny pure helpers keep it testable: `Get-GenAIWelcomeMarkerPath` (path, `-Root` for
  tests) and `Test-GenAIFirstRun` (marker-absent + env-unset → `$true`).

### Changed (thin)

- **`Invoke-GenAITuiLoop.ps1:174-…`** — the inline `/help` handler keeps its one-line
  `/help ? · /exit /quit · !<cmd>` header, and the flat command dump below it is replaced by a loop over
  `Format-GenAIHelpText -Categories (Get-GenAIHelpCategories) -Registry $script:GenAISlashCommands`.
- **Startup** — the first-run check + overview render + marker write.

### Coverage test

Mirrors `Docs.ReadmeCoverage`: every `Register-GenAISlashCommand -Name` under `Public/` (including the new
`welcome`) appears in exactly one `Get-GenAIHelpCategories` category. `help`/`exit`/`quit` are inline-handled
(not Public registrations) so they are not required by the test — they live in the preserved header line. A
new Public command without a category fails CI — so `/help` categorization can't silently drift.

## What it looks like

`/help` (full, grouped):
```
 CHAT & REPLIES
  /stream      Toggle streaming responses on/off
  /retry       Regenerate the reply to your last message
  /compact     Summarize older turns, keep the recent ones
 GIT, CHECKPOINTS & CODE
  /git         Git for the session repo (status|log|diff|…)
  /checkpoint  Save/restore conversation+workspace snapshots
  /apply       Draft a code change with AI, review the diff, apply on confirm
 TASKS (ORCHESTRATOR)
  /task        Manage orchestrator tasks (plan|run|verify|…)
 … Sessions & context · Models & providers · Host triage · Utilities · Look & feel · Extending · Help
```

First-run / `/welcome` (condensed):
```
 Welcome to PowerGenAI — a Claude-Code-style CLI for api.genai.mil.
 What it can do:
  • Chat & replies      stream, retry, compact, export …
  • Sessions & context  /session workspaces, /role, /attach
  • Git, checkpoints & code   /git, /checkpoint, /apply (AI edits, human-gated)
  • Tasks               /task — plan → run → verify a dev task
  • Host triage         /triage-* — read-only host analysis
  • … providers, themes, skills, /buildfeature
 Try: a message to chat · /task new <name> · /git status · /help for the full list
```

## Data flow

`Get-GenAIHelpCategories` (static) + `$script:GenAISlashCommands` (live registry) → `Format-GenAIHelpText`
→ lines → render (`/help`). `Get-GenAIHelpCategories` → `Format-GenAIWelcomeText` → lines → render
(first-run + `/welcome`). All read-only.

## Testing

Pure brain fully unit-tested; the loop/startup wiring is the CI-untested render layer (verified on-box).
- `Get-GenAIHelpCategories`: returns ordered categories; each entry has Title/Blurb/Commands.
- `Format-GenAIHelpText`: groups by category in order with headings; a registry command absent from the
  taxonomy lands in "Other"; each command line carries its registry description; role colors correct.
- `Format-GenAIWelcomeText`: welcome header + one line per category (Title+Blurb) + the try-this footer; no
  per-command dump.
- `Test-GenAIFirstRun` / `Get-GenAIWelcomeMarkerPath`: marker-absent+env-unset → first-run true; present or
  env-set → false; path under the given `-Root`.
- **Coverage guard** (`tests/Docs.HelpCoverage.Tests.ps1`): every Public `Register-GenAISlashCommand` name
  is in some category.
- Full Pester suite + PSScriptAnalyzer: **0 Error-severity**. New files pure ASCII (glyphs via `[char]`).

## Governance (IL5)

Pure presentation of the existing command registry + one marker file. **No execution, no AI calls, no new
gates, no writes beyond the `.welcomed` marker.** Ships to IL5 unchanged in posture.

## Out of scope / future

Interactive tour; in-context/contextual command hints; a "what's new" changelog surface; per-command help
changes. All candidate later passes.
