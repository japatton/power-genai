# Claude Code CLI — Feature Parity Checklist

**Status:** Active. Captured 2026-06-17 as the working feature inventory for making PowerGenAI feel
like the Claude Code CLI; a large batch was implemented 2026-06-18 (see the ✅ items). Remaining
unchecked items each become their own brainstorm → spec → plan when picked up.

This doc tracks *behavioural / feature* parity. The *visual / TUI rendering* target (bordered tables,
collapsible tool output, task panel, richer spinner) lives in [`ui-target.md`](./ui-target.md) — the
two are complementary.

Legend: **[x]** PowerGenAI has it · **[~]** partial / different shape · **[ ]** gap. Items marked
*(IL5: out of scope)* are deliberate non-goals given the deploy boundary and security posture.

---

## 1. Input / REPL experience

- [x] **Live slash-command dropdown** — type `/` and a filtering list of commands + descriptions
  appears above the input, arrow-key select, Enter/Tab to accept, Esc dismisses. **Implemented in the
  TUI 2026-06-17** (`Get-GenAITuiAutocomplete` + reducer/event/frame wiring); see
  [`slash-autocomplete-design.md`](./slash-autocomplete-design.md).
- [x] **`@` file-path autocomplete** — type `@<path>` and a filesystem dropdown filters files/dirs;
  Tab/Enter inserts, directories drill in. **Implemented 2026-06-18** (`Get-GenAITuiPathComplete` +
  `Get-GenAITuiCompletionState`, sharing the dropdown machinery). *Inserts a path reference; it does
  not yet auto-include file contents — use `/attach` for that.*
- [ ] **Multi-line input** — `\` continuation was removed along with the deleted line reader; not
  currently offered by the TUI input row.
- [x] **Persisted input history** — Up/Down recall across sessions
  (`Import/Save-GenAIInputHistory`).
- [x] **Reverse history search** — Ctrl+R incremental search over input history; Ctrl+R steps older,
  Enter accepts, Esc cancels. **Implemented 2026-06-18** (`Get-GenAIReverseSearchMatch` + reducer/
  event/frame wiring).
- [x] **Vim keybindings** — modal editing (`/vimode`, `Step-GenAIVimNormal`).
- [x] **`!` shell prefix** — run native PowerShell inline (human-typed only).
- [x] **`#` memory shortcut** — prefix a line with `#` to remember the rest as standing context.
  **Implemented 2026-06-18** (dispatcher in the TUI loop).
- [x] **Esc to interrupt** a **streaming** turn — cooperative, sentinel-based cancellation
  (`Test-GenAITuiInterrupt` poll + `-ShouldStop` on both streaming transports + in-band flag
  plumbing); the partial reply is kept with a `[reply interrupted by user]` history marker, type-ahead
  survives, and the `esc stops` hint shows only when the turn is actually interruptible.
  **Implemented 2026-07-07.** *(Buffered turns are not interruptible; **double-Esc** edit/rewind is
  still deferred.)*
- [ ] **Paste handling** — collapse large pastes; image paste/drag-drop. *(Images likely IL5: out of
  scope.)*

## 2. Built-in slash commands

Already mirrored: `/help` `/clear` `/model` `/models` `/compact` `/export` `/retry` `/role`
`/attach` `/stream` `/tokens` `/reload` `/provider` `/skills`.

Gaps worth considering:

- [x] **`/cost` + `/usage`** — per-session token ledger (turns + prompt/completion/total) plus the
  last reply; `/cost` adds a pricing note. **Implemented 2026-06-18** (`Get-GenAIUsage` +
  `Add-GenAISessionUsage` accumulator). *Dollar pricing isn't available from the genai.mil gateway.*
- [x] **`/context`** — with **no argument** now prints a context-window meter (% used / ~tokens /
  message count); with text it still adds a standing note. **Implemented 2026-06-18**
  (`Get-GenAIContextMeter`). Kept the existing add-note behaviour rather than renaming.
- [x] **`/doctor`** — offline environment health check (pwsh version, key set, provider, model,
  command/skill counts, saved-session count, terminal caps). **Implemented 2026-06-18** (`Get-GenAIDoctor`).
- [x] **`/rewind [n]`** — undo the last n conversation exchanges in memory. **Implemented 2026-06-18**
  (`Invoke-GenAIRewind`). *Conversation-only; working-tree/code rewind is still a separate effort.*
- [x] **`/init`** — scaffolds a `POWERGENAI.md` standing-instructions file in the cwd (never
  overwrites). **Implemented 2026-06-18** (`New-GenAIProjectContext`).

## 3. Custom commands & extensibility

- [~] **Custom slash commands** — user-authored command files with arguments / embedded context.
  *Today: Skills (`SKILL.md`) + `/buildfeature` cover this from a different angle (prompt packs +
  AI-generated commands).*
- [x] **Skills** — prompt packs auto-registered as `/<name>` (`Import-GenAISkill`).
- [ ] **MCP servers** — connect external tool servers. *(IL5: likely out of scope — would add an
  egress/tool surface the deploy boundary intentionally avoids.)*
- [ ] **Hooks** — run scripts on lifecycle events (pre/post turn, on submit). *(IL5: evaluate
  carefully — local-only hooks could be in scope; anything that executes model output is not.)*
- [ ] **Subagents** — spawn specialized agents / parallel work. *(IL5: out of scope — single
  provider-layer, no autonomous tool execution.)*

## 4. Context & memory

- [x] **Hierarchical standing instructions** — global + per-directory `POWERGENAI.md`
  (`Get-GenAISystemPrompt`); roles compose in too.
- [x] **Auto-compaction + manual `/compact`** — token-aware history trim (`Limit-GenAIHistory`) plus
  summarization of older turns.
- [x] **Context-window meter** — `/context` (no arg) prints a used/budget gauge (`Get-GenAIContextMeter`).

## 5. Sessions & state

- [x] **Session persistence** — sessions are the persistence mechanism: each session stores its
  conversation + settings, saved every turn (crash-safe), on switch, and on exit. The old `/save`/
  `/load`/`/conversations`/`/history`/`/resume` conversation store has been retired; existing saves
  **auto-migrate into sessions at startup**. `/rewind` still undoes recent turns in memory.
- [x] **Sessions / workspaces** — `/session list|new|switch|rename|rm|pin` binds a conversation +
  settings to a chosen working directory (a central `%APPDATA%\PowerGenAI\Sessions` registry); the
  active session's working dir drives `!`/`/run`/`/export`/`/attach` and per-directory `POWERGENAI.md`.
  **A (core + `/session`) shipped 2026-06-19; B (TUI session sidebar — Ctrl+S focus, `/session panel`
  toggle, auto-hidden <50 cols) and C (launch-time session picker with recent preselected +
  conversations→sessions migration) shipped 2026-06-20.** Startup picker offers resume/new/quit
  (`POWERGENAI_NO_PICKER` opt-out); if none exist it creates a `default` bound to the launch cwd.
- [~] **Checkpoint / rewind** — `/rewind` restores **conversation** state; restoring **working-tree**
  state to a point in time still needs a snapshot mechanism.
- [x] **Headless / print mode** — `Start-GenAIChat -Prompt '<text>' -OutputFormat text|markdown|json`
  runs one turn and writes the result (no banner/TUI/REPL). **Implemented 2026-06-18**
  (`Invoke-GenAIHeadlessChat`). *Named params rather than `-p`/`--output-format`; stream-json output
  not exposed.*

## 6. Display & UX polish

> Most of this section is tracked in detail in [`ui-target.md`](./ui-target.md).

- [x] **Streaming with markdown colorization** — token-by-token, buffered fallback.
- [x] **Thinking spinner** — braille spinner (`Start-GenAISpinner`).
- [ ] **Tool-call display** — collapsible blocks, syntax-highlighted diffs. *(N/A unless tool use is
  added; mostly IL5: out of scope.)*
- [ ] **TODO / task panel** — live checklist for multi-step work (see `ui-target.md`).
- [~] **Status line** — live TUI header (model / STREAM / JSON / turns / tokens / timing). *Claude
  Code's is **user-scriptable** via a shell command; ours is fixed.*
- [x] **Output styles / themes** *(2026-06-18)* — `/theme` (show/switch) and `$POWERGENAI_THEME`
  select a semantic-role color theme; built-ins **default / mono / high-contrast / nord /
  solarized-dark** plus user theme files in `%APPDATA%\PowerGenAI\Themes\*.json`. Colorizers,
  chrome, and the startup banner accent all resolve through the theme's roles.

## 7. Model & cost controls

- [x] **Model switching** — `/model`, `/models` per provider.
- [x] **Cost & usage tracking** — session token ledger via `/usage` / `/cost` (see §2). *Dollar
  pricing and rate-limit view aren't exposed by the gateway.*
- [ ] **Extended "thinking"** — escalation keywords. *(Provider/gateway-dependent; may not be
  exposed by the genai.mil gateway.)*

## 8. Permissions & safety *(deliberate design divergence)*

- [~] **Permission model.** Claude Code uses per-tool allow/deny + modes (plan / accept-edits /
  bypass). PowerGenAI's posture is **human-confirm gates** (`/buildfeature` confirm-before-save,
  never-executes-generated-code, `/run` & `!` human-typed-only) — a deliberately different and
  tighter model for IL5. *Not a gap to close; a difference to preserve.*
- [ ] **Plan mode** — propose-before-acting. *(Partly N/A without tool execution.)*

---

## Shipped so far

- 2026-06-17: live `/` slash-command dropdown (see `slash-autocomplete-design.md`).
- 2026-06-18: `@` file-path autocomplete, Ctrl+R reverse history search, `#` memory shortcut,
  `/usage`+`/cost` ledger, `/context` window meter, `/doctor`, `/rewind`, `/resume`, `/init`,
  and headless `Start-GenAIChat -Prompt … -OutputFormat …`.
- 2026-06-18: **bordered markdown tables + inline-span color** (segment-line model:
  `Get-GenAIInlineSegment`, `Format-GenAITable`, `Format-GenAISegmentRow`); see
  [`ui-target.md`](./ui-target.md) §1–3.
- 2026-06-18: **themes / output styles** — `/theme`, `$POWERGENAI_THEME`, semantic-role color
  model (truecolor + nearest-16 fallback), built-ins + `%APPDATA%\PowerGenAI\Themes\*.json`.
- 2026-06-19: **sessions / workspaces (Sub-project A)** — `/session list|new|switch|rename|rm|pin`
  over a central `%APPDATA%\PowerGenAI\Sessions` registry; a session binds a conversation + settings
  to a working directory that drives `!`/`/run`/`/export`/`/attach`/`POWERGENAI.md`; startup resumes
  the most-recently-used session, saved on exit.
- 2026-06-20: **sessions / workspaces (Sub-projects B + C)** — TUI **session sidebar** (Ctrl+S
  focus, `/session panel` toggle, color-coded, auto-hidden <50 cols) and a launch-time **session
  picker** (resume/new/quit, recent preselected, `POWERGENAI_NO_PICKER` opt-out) plus per-turn
  crash-safety save.
- 2026-06-20: **conversations → sessions retirement** — `/save`/`/load`/`/conversations`/`/history`/
  `/resume`/`/rename` removed; old saves **auto-migrate into sessions** on first launch (`/export`
  kept); `/doctor` now reports a saved-session count.
- 2026-06-20: **live battery in the TUI header** — combined battery % with charging bolt, colored by
  level, throttled probe.

## Remaining (by rough priority)

1. **Working-tree checkpoint/rewind** — pair `/rewind` with a code-snapshot mechanism.
2. **User-scriptable status line** — UI polish. *(Output styles / themes shipped 2026-06-18.)*
3. **`@` content inclusion** — make `@path` optionally inline file contents (today it inserts a path).
4. **Double-Esc edit/rewind** and **buffered-turn interrupt** — the remaining slivers of the interrupt
   story (streaming-turn Esc-interrupt shipped 2026-07-07).

Everything involving external tool execution, MCP, subagents, hooks that run model output, or
extended "thinking" is **out of scope by design** — the value is the *interaction* parity, not the
autonomy.
