# PowerGenAI

A modular **PowerShell 7.6+** AI assistant — a Claude-Code-style chat client that runs as a
full-screen **TUI** in your terminal. Built for the DoD **`api.genai.mil`** gateway (the
default backend), with switchable providers for working away from IL5: local **Ollama**,
self-hosted **OpenWebUI**, and the **Claude Code CLI**.

You get streaming chat with colorized markdown, mouse-driven scrollback and selection, slash
commands with Tab-completion, persona roles, per-directory standing instructions, file
attachments, a host-triage toolkit, prompt-pack skills, a pure-PowerShell **git** engine with
AI-assisted **`/apply`** code changes, a durable **`/task`** orchestrator, and an AI-assisted
**`/buildfeature`** command that writes new commands for you under a human confirm gate.

> The name is intentionally vendor-neutral: genai.mil onboards models from multiple vendors,
> so the tooling is branded **PowerGenAI** rather than to any single model family.

---

## Highlights

- **Full-screen TUI by default** — persistent header (model, provider, stream/JSON badges,
  token totals, last-turn timing), 5000-line scrollback (mouse wheel, PgUp/PgDn,
  Ctrl+Home/End), drag-selection with Ctrl+C copy, a pixel-art robot mascot (sixel), a
  thinking spinner, and a gradient shimmer on launch. (Hosts without a real console aren't
  supported interactively — use headless mode, `Start-GenAIChat -Prompt`, there.)
- **Themeable colors** — a semantic-role color model drives markdown (inline code, bold, italics,
  and links included), glyphs, tables, chrome, and the banner accent; switch with `/theme` or
  `POWERGENAI_THEME` (built-ins + user JSON themes).
- **Token-by-token streaming** with colorized markdown — the line being written shows as it
  arrives (tables and code fences appear once complete) — and a buffered fallback when the
  gateway can't stream.
- **Multi-provider** — `stark` (the DoD gateway, default), `ollama`, `openwebui`, and
  `claude` (shells out to your logged-in Claude Code CLI in pure-chat mode).
- **Personas & context** — `/role` presets, `POWERGENAI.md` standing instructions (global +
  per-directory), `/context` for ad-hoc memory, `/attach` for one-shot file context.
- **Markdown memory** — `/remember` a fact and it persists as an editable markdown file (global or
  per-workspace). An index of what you've told it rides into every prompt, and each turn the facts
  **relevant to what you just typed** are injected in full (`/recall <name>` forces one the scorer
  missed). `/memory` curates them; **`/memory distill`** has a fast model propose facts from the
  conversation — every one gated by your `y`, and never overwriting a fact you wrote yourself; and
  every change commits to a git repo in the store, so **`/memory history`** and **`/memory undo`**
  work without a `git` binary installed.
- **Sessions / workspaces** — persistence is built on switchable **sessions**: each binds a
  conversation plus its settings to a working directory. A launch **picker** resumes or starts
  one, a TUI **sidebar** (Ctrl+S) shows them at a glance, and old `/save` conversations are
  **auto-migrated** into sessions on first launch. `/export` writes a Markdown transcript.
- **Live header readouts** — the TUI header tracks model, provider, stream/JSON badges, token
  totals, last-turn timing, and the host **battery %** (charging bolt, color by level).
- **Host triage** (read-only collection → AI analysis, secrets redacted) — processes,
  services, connections, persistence, scheduled tasks, events, sysinfo, plus
  `/explain-error`, `/summarize-log`, and `/vet-command`.
- **Skills** — drop a `SKILL.md` prompt pack in a folder and it becomes a slash command.
  Built-ins: `/code-review`, `/commit-msg`, `/readme`, `/oneshot-script`.
- **`/gauntlet`** — measures how well a generation prompt actually performs against the model your
  gateway serves, so prompt changes stop being guesses. Bundled benchmark packs are **data, never
  code**. It is the one command that **executes model-authored code**, so it is off unless you set
  two environment variables deliberately, names the isolation it requires rather than choosing one,
  and asks you to type `gauntlet` before each run. Defaults to three samples per spec, because one
  run is an anecdote — the same prompt has scored 5/5 and then 3/5 back to back.
- **`/buildfeature`** — the model writes a new command; static validation (AST, command and
  parameter resolution, schema checks) plus a fast-model critique review it; **you** approve
  before anything is saved, and every run is audit-logged. Generated code is never executed
  by the pipeline.
- **Git, checkpoints & AI-apply** — a pure-PowerShell git engine (no `git.exe`) over the session's
  working directory: **`/git`** (init/status/log/diff/add/commit/branch/checkout, with AI-drafted
  commit messages), **`/checkpoint`** (conversation + workspace snapshots), and **`/apply`** — the
  model drafts a code change, you review a per-file diff, and on your confirm it auto-checkpoints
  then writes. Generated code is never executed.
- **`/task` — the orchestrator** — a durable, resumable dev-agent workflow: describe a goal, let the
  model **plan** it into ordered steps, then **run** each step through the gated `/apply` pipeline,
  with an opt-in **verify** loop that runs your own (human-authored) test command in isolation. Every
  write stays behind a confirm; ships to IL5 with execution off by default.

---

## Requirements

- **PowerShell 7.6+** (`pwsh`). The manifest enforces it — importing under Windows
  PowerShell 5.1 fails fast. Install with `winget install Microsoft.PowerShell`.
- **Windows Terminal** recommended (the TUI's mouse, truecolor, and sixel features key off
  it). Any real console works; hosts without one aren't supported interactively — use headless
  mode (`Start-GenAIChat -Prompt`) there.
- For the default `stark` provider: network access to **`https://api.genai.mil`** and an API
  key. Other providers have their own requirements (see **Providers**).
- **Microsoft Word** — only for `/analyze-pdfs` (Word COM text extraction).

---

## Installation

1. Place the module folder — named **`PowerGenAI`** — on your pwsh module path:

   ```
   $HOME\Documents\PowerShell\Modules\PowerGenAI\
       PowerGenAI.psd1
       PowerGenAI.psm1
       Public\
       Private\
       Skills\
       Gauntlet\
       Roles\
   ```

   Those seven items are the complete deployment — nothing else from the repo is needed on a
   target box. Rather than copying them by hand, build the deployable from a checkout:

   ```powershell
   ./build.ps1 -Task Package     # -> dist\PowerGenAI-<version>.zip + .manifest.txt
   ```

   The zip holds exactly those seven items under one `PowerGenAI` folder, so it expands straight
   into a `Modules` directory. The task proves the staged copy imports on its own before zipping
   it, and the manifest lists a SHA-256 for every file and for the archive, plus the commit it was
   built from — so what arrives on the far side of an air gap can be checked against what left.
   On the target, `/doctor` warns if any dev-only file is sitting beside the module.

2. Import and start:

   ```powershell
   Import-Module PowerGenAI
   Start-GenAIChat
   ```

> The folder **must** be named `PowerGenAI` for `Import-Module PowerGenAI` to resolve by name.

---

## Configuration

| Environment variable | Purpose |
|---|---|
| `GENAI_API_KEY` | Gateway key for the default `stark` provider (legacy `GEMINI_API_KEY` still honored) |
| `GENAI_FAST_MODEL` | Cheap/fast model id for auxiliary AI calls: `/buildfeature`'s critique, `/apply`'s critique (also used by `/task run` and `/task verify`'s auto-fix loop), `/compact`'s summary, and `/memory distill` |
| `POWERGENAI_PROFILE` | `il5` (default) or `open`. `open` relaxes accreditation-only controls on a non-accredited workstation; anything unrecognised resolves to `il5` |
| `POWERGENAI_NO_AUDIT` | Skip audit logging. Honoured **only** under `POWERGENAI_PROFILE=open`; ignored under `il5` |
| `POWERGENAI_ENABLE_GAUNTLET` | Gate 1 for `/gauntlet`. Unset by default; the command is inert without it |
| `POWERGENAI_GAUNTLET_BACKEND` | Gate 2: names the required isolation (`account:<name>`, or `dev-unsandboxed` on a dev box). No default — unset means refuse |
| `POWERGENAI_GAUNTLET_DEV_UNSANDBOXED` | Second opt-in for the no-isolation dev backend; refused outright on Windows |
| `POWERGENAI_GAUNTLET_SECRET` / `POWERGENAI_GAUNTLET_VAULT` | Secret name and vault for the sandbox account credential (SecretManagement). Never prompts; a failed lookup is a refusal |
| `POWERGENAI_PROVIDER` | The provider for any session that has not chosen its own with `/provider`: `stark` (default), `ollama`, `openwebui`, `claude`. A session keeps the provider it last used |
| `POWERGENAI_OLLAMA_URL` | Ollama base URL (default `http://localhost:11434`) |
| `POWERGENAI_OPENWEBUI_URL` / `POWERGENAI_OPENWEBUI_KEY` | OpenWebUI base URL + API key (both required for that provider) |
| `POWERGENAI_CLAUDE_MODEL` | Default model for the `claude` provider when no claude-family `/model` is set (otherwise `sonnet`) |
| `POWERGENAI_HISTORY_TOKENS` | How much of the conversation is sent each turn, in approximate tokens (1000–2000000). Default: 64000 on the gateway, 12000 on `ollama`/`openwebui`. Older messages past the budget stay in your session but are no longer sent — the chat says so when that starts, and again if it takes an attached file with it. `/context` shows the budget in force; `Start-GenAIChat -MaxHistoryTokens` overrides both |
| `POWERGENAI_NOCOLOR` | Plain-text mode (also disables the TUI) |
| `POWERGENAI_NOANIM` | Disable the spinner and shimmer animations |
| `POWERGENAI_NOSIXEL` | Disable the sixel mascot (use if your terminal prints garbage at launch) |
| `POWERGENAI_THEME` | Startup color theme: `default`, `mono`, `high-contrast`, `nord`, `solarized-dark`, or a user theme name |
| `POWERGENAI_VIMODE` | Start with vim keybindings enabled (same as `/vimode on`) |
| `POWERGENAI_NO_PICKER` | Skip the launch session picker and resume the most-recent session |
| `POWERGENAI_NO_PASTE` | Turn off paste handling in the input row (pasted text then arrives as individual keystrokes, and each pasted line break sends) |
| `POWERGENAI_NO_WELCOME` | Skip the first-run capability overview |
| `POWERGENAI_NO_DISTILL` | Disable the automatic distillation offers before `/compact` and at exit (`/memory distill` still works) |
| `POWERGENAI_NO_MEMORY_GIT` | Stop committing memory changes: `/memory undo` refuses (nothing trustworthy to revert to) and `/memory history` stops gaining new entries; reads, `/memory list`, and staleness are unaffected |
| `POWERGENAI_FORCE_TUI` | Force the full alt-screen TUI (the default resolves to a safe no-alt-screen mode on pwsh 7.6.x) |
| `POWERGENAI_ENABLE_VERIFY` | Master switch for `/task verify` command execution — **off** by default (kept unset on IL5) |
| `POWERGENAI_VERIFY_MAX_ROUNDS` | Cap on the `/task verify` auto-iterate loop (default 3) |
| `POWERGENAI_VERIFY_TIMEOUT_SEC` | Timeout for a verify command run, in seconds (default 300) |

**Default model:** lives in exactly one place — `Private\Get-GenAIDefaultModel.ps1`. Switch
models per-session with `/model <id>`.

---

## Using it

Type a message to chat; the reply streams in. Type `/help` (or `?`) for the command list.
Prefix a line with **`!`** to run native PowerShell, or **`#`** to remember the rest of the line as
standing context. **Up/Down** recalls input
history (persisted across sessions); **Ctrl+R** reverse-searches it; **Tab** completes `/commands`.

**Enter** sends. **Shift+Enter** (or Ctrl+Enter, or Ctrl+J — terminals differ in which they pass
through) starts a new line instead, so a message can run to several lines; the input box grows to
five rows and scrolls with the cursor beyond that. **Pasting** inserts the whole clipboard as one
block, line breaks included, and never sends by itself — you press Enter when it reads right.
`!` and `/run` execute a single line only: a multi-line input there is refused rather than run,
because the box cannot show all of a long paste. Set `POWERGENAI_NO_PASTE` to turn the paste
handling off and have pasted text arrive as plain keystrokes, as it did before.

Typing **`/`** opens a live command dropdown, and typing **`@`** opens a file-path dropdown
(arrow keys to move, Tab/Enter to accept, Esc to dismiss; directories drill in).

**In the TUI:** scroll with the mouse wheel / PgUp / PgDn / Ctrl+Home / Ctrl+End; drag to
select text and **Ctrl+C** to copy it (Shift+drag for the terminal's native selection);
Ctrl+C with nothing selected clears the input line.

Press **Esc** while a reply is **streaming** to stop it — the partial reply is kept (marked
`[reply interrupted by user]`) and anything you typed while it streamed is preserved. The `esc stops`
hint appears on the thinking line only while a turn is actually interruptible; buffered turns
(`/stream` off, or the buffered fallback) cannot be interrupted.

The input line is a rounded box that grows to wrap your text across up to five rows, and a
footer strip beneath it shows the active session · model · git branch · task at a glance.
Replies open with a `●` bullet, and while the model is thinking the status line shows live
verbs and the elapsed seconds. (On a small terminal — height < 15 or width < 40 — the box and
footer collapse back to the classic single-row input.)

### Command reference

**Session & UI**

| Command | What it does |
|---|---|
| `/help`, `?` | List all commands, grouped by capability |
| `/welcome` | Show the capability overview (first-run intro) |
| `/exit`, `/quit` | End the session |
| `/session [list\|show\|new\|switch\|rename\|rm\|pin]` | List, preview, create, or switch sessions/workspaces (see **Sessions / workspaces**) |
| `/clear` | Wipe the conversation history |
| `/copy` | Copy the last AI reply to the clipboard |
| `/stream` | Toggle token streaming |
| `/theme [name]` | Show or switch the color theme (`default`, `mono`, `high-contrast`, `nord`, `solarized-dark`, + user themes) |
| `/tokens` | Toggle per-reply token usage display |
| `/usage`, `/cost` | Show the session token ledger, including how many prompt tokens the provider served from its cache when it reports that (`/cost` adds a pricing note) |
| `/doctor` | Offline environment health check |
| `/init` | Scaffold a `POWERGENAI.md` standing-instructions file in the current directory |
| `/vimode [on\|off]` | Toggle vim keybindings (Normal/Insert/Visual) for the input line |

**Models & providers**

| Command | What it does |
|---|---|
| `/models` | List models on the active provider |
| `/model <id>` | Switch the active model |
| `/provider [name]` | Show or switch the AI backend (`stark`, `ollama`, `openwebui`, `claude`) |

**Transcript & history**

| Command | What it does |
|---|---|
| `/export [path\|clip]` | Write a Markdown transcript (or copy it) |
| `/retry` | Regenerate the last reply |
| `/rewind [n]` | Undo the last n conversation exchanges (default 1) |
| `/compact [focus]` | Summarize older turns into a recap and keep the recent ones (optional focus hint) |

> Persistence lives in **sessions** — see the `/session …` row under **Session & UI** and the
> **Sessions / workspaces** section below.

**Personas & context**

| Command | What it does |
|---|---|
| `/role [name\|none]` | List, activate, or clear a persona (built-ins: `ops-analyst`, `ps-engineer`) |
| `/context [text]` | Add a standing note, or with no text show the context-window meter |
| `/attach [path\|clear]` | Stage a file (≤200KB) to send with your next message |
| `/remember [--global\|--workspace] [--type <t>] <fact>` | Record a durable fact in the markdown memory store |
| `/memory [list\|show <name>\|rm <name>\|search <term>\|promote <name>\|demote <name>\|history [n]\|undo\|distill]` | List and curate remembered facts, view recent memory-store history, or undo the last change |
| `/recall [name\|clear]` | Force a remembered fact into your next message in full, whatever it scores (no arg lists the queue; `clear` empties it) |

**Host triage & utilities** *(read-only collection → AI analysis; secrets redacted)*

| Command | What it does |
|---|---|
| `/triage-processes`, `/triage-services`, `/triage-connections`, `/triage-persistence`, `/triage-tasks`, `/triage-events` | Collect + analyze that host surface (optional focus hint) |
| `/sysinfo` | System overview analysis |
| `/explain-error [text]` | Explain the last error (or pasted text) |
| `/summarize-log <path>` | Summarize a log file |
| `/vet-command <cmd>` | Explain + risk-assess a command **without running it** |
| `/man <cmd>` | Show a command's built-in help |
| `/review <file>` / `/research <topic>` | File review / structured research prompt |
| `/ping <host>` | Latency / packet-loss check |
| `/analyze-pdfs <folder>` / `/getfilecontent <folder>` | PDF text extraction / folder aggregation |
| `/screenshot [path\|clip]` | Capture the primary screen to a PNG (or copy it to the clipboard) |
| `/run <command>`, `!<command>` | Run native PowerShell locally |

**Extending**

| Command | What it does |
|---|---|
| `/skills` | List installed skills |
| `/code-review`, `/commit-msg`, `/readme` | Built-in skills (git/repo-aware prompts) |
| `/oneshot-script <description>` | Built-in skill: write a complete PowerShell 7 script from a plain-language description |
| `/buildfeature <description>` | Have the model build a new command (human-gated) |
| `/gauntlet [list\|run\|report\|compare\|rm]` | Measure a generation prompt's pass rate against the served model — **executes generated code; off unless two env vars are set** |
| `/reload` | Hot-reload all features without restarting |

**Git, checkpoints & code changes** *(a pure-PowerShell git engine — no `git.exe` — over the active session's working directory; see **Git, checkpoints & AI-apply** below)*

| Command | What it does |
|---|---|
| `/git [status\|log\|diff\|add\|commit\|branch\|checkout\|init]` | Git for the session repo; a bare `/git commit` drafts an AI commit message from the staged diff |
| `/checkpoint [save\|list\|restore <id>\|rm <id>]` | Save/restore conversation + workspace snapshots — your undo net |
| `/apply <instruction>` | Have the model draft a code change (reference files with `@path`), review the diff, and write it on confirm — auto-checkpoints first; never executes the code |

**Tasks — the orchestrator** *(a durable, resumable dev-agent workflow; see **Tasks — the orchestrator** below)*

| Command | What it does |
|---|---|
| `/task [list\|new\|show\|switch\|pause\|resume\|done\|abandon\|rm\|panel]` | Create and manage tasks (goal + working dir + steps + status; one active at a time); `panel` toggles the TUI task sidebar |
| `/task edit [goal <text>\|verify <command>]` | Edit the active task's goal or verify command after creation (editing verify re-arms the typed `run` confirm) |
| `/task step [add <desc>\|rm <n>\|skip <n>\|done <n>\|reset <n>]` | Add/remove/re-status the active task's steps (`<n>` is the 1-based step number) |
| `/task plan` | Ask the model to decompose the active task's goal into an ordered step list you approve |
| `/task run [all\|<n>]` | Apply the next actionable step — or autopilot through the steps — via the gated `/apply` pipeline |
| `/task verify [enable\|disable]` | Run the task's human-authored verify command in isolation (opt-in, gated, off by default) |

### Headless / scripting

Run a single turn non-interactively (no banner, TUI, or REPL) and write the result to the pipeline:

```powershell
Start-GenAIChat -Prompt 'Summarize TLS 1.3 in two sentences.'                    # plain text
Start-GenAIChat -Prompt 'List three IL5 logging tips' -OutputFormat markdown      # markdown
Start-GenAIChat -Prompt 'What is STIG?' -OutputFormat json                         # { model, reply, usage, ok, error }
Get-Content .\app.log -Tail 200 | Start-GenAIChat -Prompt 'What went wrong here?'   # piped text is attached
Start-GenAIChat -Prompt '/summarize-log C:\logs\app.log'                            # a prompt-building command
```

- **Piped input** is attached to the turn (same 200KB cap as `/attach`). With no `-Prompt`, the piped
  text is the prompt.
- **Slash commands:** only commands that *build a prompt* run headless — skills, the `/triage-*`
  bundle, `/summarize-log`, `/explain-error`, `/vet-command`. Commands that change something
  (`/remember`, `/session`, `/memory` …) and the interactive ones (`/buildfeature`, `/task`) are
  refused with a reason, because headless input may come from a script rather than a person. A
  mistyped `/command` is an error, not a message to the model.
- **Failures** set `$LASTEXITCODE` to 1 and say why — the gateway's own error, or the reason a
  command was refused — on the error stream for `text`/`markdown` and in `error` for `json`.
  Standard output stays empty, so a failure never looks like an empty answer.

---

## Providers

The default is **`stark`** — the `api.genai.mil` gateway — and an IL5 deployment never needs
anything else. The other providers exist for development and testing away from IL5:

| Provider | Setup | Notes |
|---|---|---|
| `stark` | `GENAI_API_KEY` | The default. OpenAI-compatible gateway. |
| `ollama` | A running Ollama; optional `POWERGENAI_OLLAMA_URL` | Local models (`llama3.2:3b` etc. — use `/models` then `/model`). |
| `openwebui` | `POWERGENAI_OPENWEBUI_URL` + `POWERGENAI_OPENWEBUI_KEY` | Self-hosted; key from Settings → Account → API Keys. |
| `claude` | The Claude Code CLI installed and logged in | Shells out per turn in **pure-chat mode** (all tools disabled: `--tools "" --disallowedTools mcp__* --safe-mode`); session-threaded for cheap follow-ups; buffered (no token streaming). |

Switch with `/provider <name>`; the header shows `provider:model` whenever you're off the
default. The choice is saved with the session. A session that has never chosen starts on
`POWERGENAI_PROVIDER`, or on the gateway when that is unset. `/buildfeature` works under any provider, including `claude`: the structured JSON
envelope needs an HTTP provider, and under a CLI provider it uses the fence contract instead.

## Sessions / workspaces

A **session** binds a conversation plus its settings (model, role, provider) to a working
directory you choose — like a project workspace. Sessions are PowerGenAI's single persistence
mechanism; they live in a central registry at
`%APPDATA%\PowerGenAI\Sessions\<safe-name>\session.json`. Conversations saved under the old
`/save` store are **migrated into sessions automatically** the first time you launch.

- **`/session`** (or `/session list`) lists sessions, newest-used first (pinned ones float to
  the top); the active one is marked `*`. Each row now shows the session's **model** and a
  relative **last-used** time.
- **`/session show [name]`** previews a session (bare = the active one) before you switch:
  its working directory, model, provider, role, pinned flag, created/last-used times, and
  message count.
- **`/session new <name> [path]`** creates a session bound to `path` (defaults to the current
  working directory) and switches to it. **`/session switch <name>`** loads another session's
  conversation, settings, and working directory. **`/session rename [old] <new>`**,
  **`/session rm <name>`**, and **`/session pin`/`unpin <name>`** round out management.
- The active session's **working directory** is where `!`/`/run` execute, where `/export` and
  `/attach` resolve relative paths, and which directory's `POWERGENAI.md` is loaded — without
  ever changing your host shell's location.
- A TUI **session sidebar** lists your sessions alongside the chat: focus it with **Ctrl+S**,
  toggle it with **`/session panel`** (it is color-coded and auto-hides under 50 columns).
- On launch a **session picker** offers to resume the most-recently-used session, start a new
  one, or quit (the recent one is preselected); set `POWERGENAI_NO_PICKER` to skip straight in.
  If no sessions exist it creates a `default` session bound to the launch directory. The active
  session is saved every turn (crash-safe), on switch, and on exit.

## Personas & standing context

- Every turn starts with a short **base prompt** the client writes itself: today's date, your
  shell and platform, that the model cannot run commands or read files on its own, and (in the
  TUI) how replies are displayed. It contains no path, user name or machine name. Roles and
  `POWERGENAI.md` follow it, so they take precedence where they speak to the same thing.
- **Roles** are markdown files whose body becomes a standing system prompt: built-ins live in
  `Roles\`, yours go in `%APPDATA%\PowerGenAI\Roles\<name>.md` (an optional `---` frontmatter
  block can carry a `description:`). The active role is persisted with the session (restored on
  `/session switch`).
- **`POWERGENAI.md`** holds standing instructions loaded at startup: a global file at
  `%APPDATA%\PowerGenAI\POWERGENAI.md` plus one in the directory where you launch — per-host
  or per-project facts the model should always know.
- Both compose into a system prompt that is sent with every turn but never trimmed and never
  stored in your history.

## Memory

PowerGenAI keeps a **wiki-style markdown memory**: one fact per file, human-readable and
human-editable, living beside Sessions under the app-data dir
(`%APPDATA%\PowerGenAI\Memory\` on Windows, `~/.config/PowerGenAI/Memory/` elsewhere).

- **`/remember <fact>`** writes a fact. `--type user|project|feedback|reference` sets its kind
  (**default `project`**); scope follows the type — `user` and `feedback` facts go to the **global**
  store (they follow you between projects), `project` and `reference` facts to the **current
  workspace** — and `--global`/`--workspace` overrides that. `--type` with no value is an error, not
  a fact.
- A fact's **name comes from its first ~6 words**, and the name is the file's identity. Two facts
  with the same six-word opening would collide, so `/remember` **refuses** rather than overwrite:
  it prints the existing fact and its path, and you reword the opening, edit that file, or
  `/memory rm <name>` first. Re-remembering the *same* text updates it in place. Names are
  **Unicode-aware** — a fact written in Cyrillic, CJK, or accented Latin is named in its own script —
  but a fact whose opening words contain no letters or digits at all (`/remember !!!`) is refused,
  because no name could be derived from it.
- **`/memory`** lists every fact with its type, scope, **source** (`human` for anything you wrote,
  `distilled` for a model-proposed fact you approved), age, how often *and how recently* it's been
  recalled (`x3 12d`, or `never`), and a `stale` marker (with a prune hint) when anything qualifies —
  see **Staleness** below. `show`, `search`, `rm` (confirms),
  and `promote`/`demote` (move between scopes) round it out; `history`/`undo` are covered next.
- A generated **index** of names and summaries rides into the standing prompt on every turn, capped
  at 8000 characters. `/context` reports what the standing prompt costs, separately from history.
  The index is re-read on every write, on `/session switch` (so it always matches the active
  workspace), and on `/reload` — which is how you pick up a **hand edit** to a memory file
  mid-session.
- Each file's `triggers:` line is a comma-separated keyword list; `/memory search` matches against
  it, and it's what the relevance scorer below weighs heaviest.

**Distillation (AI-proposed memories).** `/memory distill` asks a fast model (`GENAI_FAST_MODEL`) to
read the recent conversation and propose facts worth keeping. You are shown each candidate one at a
time — its type, scope, name, description, and full body (and, for an update, the existing body it
would replace) — and **nothing is written without your `y`**. There is deliberately no "accept all".
Accepted facts are stored with `source: distilled`, so `/memory list` always shows which facts a
model authored rather than you.

A model can never alter a fact you wrote. A candidate is discarded before you are even asked if it
duplicates one of your `human` facts — either because it *reads* like that fact, or because the file
it would be written to already holds one. That second check reads the actual file the write would
open, so it cannot be fooled by a name that spells itself differently from its file. Only `distilled`
facts can be updated, and an accepted update rewrites the matched fact in place rather than adding a
near-copy beside it.

You are also offered distillation at two moments where facts would otherwise be lost — **before
`/compact` summarizes the conversation away** (skipped when there's nothing to compact yet), and
**when you exit**. Each is a single yes/no question, and declining costs one keystroke. The automatic
offers put a 60-second bound on the model call so a stalled gateway can't hold up a compaction or an
exit (the `claude` provider shells out and can't be bounded that way); an explicit `/memory distill`
is unbounded, since you asked for it. Set `POWERGENAI_NO_DISTILL` to switch off both automatic offers
while keeping `/memory distill` working.

Every decision — accepted, declined, discarded, or error — is appended to `Logs\memory-audit.jsonl`.
`discarded` is a candidate PowerGenAI refused on your behalf because it duplicated one of your `human`
facts; it is kept separate from `declined` (a candidate *you* said no to) so the log can show that the
never-touch-your-facts rule actually fired. Neither ever records the candidate's body — only its
one-line description.

**Relevance recall.** Each turn, PowerGenAI scores your facts against your message (and, at half
weight, its own previous reply) and injects the **full bodies** of the top matches — up to 3 facts and
6000 characters — alongside the always-on index. A match is scored on `triggers` (heaviest), then
`name` and `description`, then `body`; one trigger word in your own message is enough to qualify.
`/remember` derives trigger keywords from your fact automatically, and you can edit the `triggers:`
line to tune what fires. Only the message you **type** is scored — a file staged with `/attach` is
sent to the model but never scored, so hundreds of words of attached data can't drown out your own;
use `/recall <name>` when you want a fact that relates to the attachment.

When anything is injected, an interactive session shows a dim `Recalled: <names>` line, so an answer
is never silently shaped by a fact you cannot see (a headless `-OutputFormat json` run still recalls
the same facts but skips the notice, to keep its output machine-parseable). If the scorer misses — it
matches words, not meaning, so it will — **`/recall <name>`** forces a fact in for your next message.

A recalled fact's `[[wikilinks]]` contribute one hop of "see also" names and summaries, never whole
bodies, so linking facts together stays cheap. `/context` counts recall in its **standing** figure,
but that figure reflects the **most recent turn's** recall — it reads 0 before your first message of
a session and after a turn that recalled nothing, even though the next turn may spend ~1500 tokens on
it.

Matching is lexical and word-based, so recall is weak for scripts that don't delimit words with
spaces (Chinese, Japanese, Thai …): such a fact **stores** and lists fine, but the scorer is unlikely
to fire on it — reach for `/recall <name>`, or give the fact ASCII `triggers:`.

**History and undo.** Every write, removal, and scope move commits the memory store to a git
repository at the store root — created automatically the first time it's needed, using PowerGenAI's
own pure-PowerShell git engine, so **no `git` binary is required**. `/memory history [n]` lists the
`n` most recent commits (default 15), newest first, tagging `[checkpoint]` the safety commits undo
makes for itself — undo skips those, so an unmarked top line would read as the thing about to be
reverted when it is not. `/memory undo` says how many it stepped over, then shows what it's about to revert —
the commit's subject *and* the files that revert would change — asks to confirm, then reverts it, and
that revert is itself committed, so undoing an undo works. The file list matters because each commit
syncs the whole store: a hand edit made since the last commit rides along in the next `remember:`
commit, so undoing it reverts that edit too (recoverably — undo an undo to get it back).

Undo is careful about content it never committed: the store is meant to be hand-edited, so before
reverting, undo first checkpoints any uncommitted `.md` changes it finds (a hand edit, a
hand-created file) as their own commit, so nothing is lost, and tells you the checkpoint's short sha.
It refuses outright — asking nothing, reverting nothing — when `POWERGENAI_NO_MEMORY_GIT` disables
history (there's nothing trustworthy to revert to) or when there isn't yet a prior change to go back
to.

The repository is ordinary git: if you have the real `git` installed, you can `git log`, `git diff`,
or `git checkout` inside the store yourself to inspect or recover anything by hand. Set
`POWERGENAI_NO_MEMORY_GIT` to stop new commits from being made — reads, `/memory list`, and
staleness keep working exactly as before.

**Staleness.** `/memory list` shows each fact's age plus how many times and how long ago it was
recalled (`x3 12d` — three recalls, the last 12 days ago), and marks a fact `stale` when it has
**never** been recalled *and* hasn't been updated in 90 days. Both conditions must hold, so a fact
you rarely need but do occasionally use is never flagged. Nothing is ever deleted for you — the
marker is only a prompt to run `/memory rm` yourself if you agree. Recall counts live in an
un-versioned sidecar beside the store, keyed per scope — the same name in global, in this workspace,
and in another workspace each keep their own count — and are not part of the git history.

## Profiles — IL5 and open

PowerGenAI ships configured for an IL5 deployment. Some of that exists for the **accreditation**
rather than for engineering reasons, and on an ordinary workstation it is friction: PSScriptAnalyzer
is treated as permanently absent, `/gauntlet` demands a provisioned account plus a secret vault, and
audit logging is mandatory.

Set `POWERGENAI_PROFILE=open` on a non-accredited machine. `/doctor` reports which profile is active
and what it changed, so the answer is never inferred from behaviour.

**What `open` relaxes** — accreditation artifacts only:

| | `il5` (default) | `open` |
|---|---|---|
| PSScriptAnalyzer missing | silent (never installed on IL5) | warns that the gate did not run |
| `/gauntlet` dev backend on Windows | refused — a deployed host must name real isolation | permitted, still needing its own opt-in |
| `POWERGENAI_NO_AUDIT` | ignored | honoured |
| Deploy boundary | enforced (only code ships) | not applicable |

**What `open` does NOT change.** These protect the person at the keyboard rather than the
accreditation, so no profile relaxes them — and a test asserts they are identical in both:

- every write stays behind a human confirm (`/apply`, `/buildfeature`, `/task run`)
- model output is never piped into `/run` or `!`
- generated code is still statically validated before `/gauntlet` executes it
- a distilled memory never overwrites a human-authored fact

`/task verify` and `/gauntlet` also still require their own opt-in under both profiles: convenience
is not a reason to make an executing capability easier to trigger by accident.

An unrecognised value resolves to `il5`. A typo must not silently grant relaxations.

## Themes

PowerGenAI colors output through a **semantic-role model** — markdown, status glyphs, tables, TUI
chrome, and the startup banner accent all map roles (`heading`, `code`, `glyph-ok`, `header-title`,
`notice-warn`, …) to colors, so a theme restyles the whole UI consistently. Themes emit 24-bit
truecolor on capable terminals and fall back to the nearest of the 16 console colors elsewhere.

- Switch at runtime with `/theme` (no arg lists themes; `/theme <name>` activates one) or set
  `POWERGENAI_THEME` to pick the startup theme.
- Built-ins: `default`, `mono`, `high-contrast`, `nord`, `solarized-dark`.
- Add your own as JSON files in `%APPDATA%\PowerGenAI\Themes\*.json`; any roles you omit inherit
  from the default theme, so a partial theme is safe.

## Skills

A skill is a folder with a `SKILL.md` — frontmatter (`name`, `description`, optional
`context`) plus an instruction body — and it auto-registers as `/<name>`. Built-ins ship in
`Skills\`; add your own under `%APPDATA%\PowerGenAI\Skills\`. The optional `context` key pulls
read-only repo state from a fixed allowlist (`git-diff-staged`, `git-diff`, `git-status`,
`repo-tree`) — skills never run arbitrary commands.

## `/buildfeature` — AI-assisted feature generation

`/buildfeature <description>` asks the model to write a new slash command, then puts it
through a static pipeline before you ever see a save prompt:

1. Generation uses a structured JSON envelope when the gateway supports it (probed once per
   session, with a fence fallback) and can target either command type — **Action** (runs
   locally) or **Prompt** (composes a message for the model). `--example <cmd>` injects an
   existing command as a reference.
2. Validation is **static only** — AST parse, command/parameter resolution against your real
   session, gateway body-schema checks — with up to three self-correcting retries, plus an
   advisory critique pass from a fast model (`GENAI_FAST_MODEL`).
3. You get a numbered preview (and a diff when overwriting) and a **confirm-before-save**
   prompt. Nothing is written until you approve; the pipeline never executes generated code.
4. Every run appends to `Logs\buildfeature-audit.jsonl`. After saving, `/reload` activates
   the command and a suggested test invocation is printed.

---

## Git, checkpoints & AI-apply

PowerGenAI carries its **own git implementation in pure PowerShell** — it reads and writes `.git`
objects (loose and packfiles) directly, so version control works with **no `git.exe`** on the box.
Everything below operates on the **active session's working directory**.

- **`/git`** — the cockpit: `/git init`, `status`, `log [n]`, `diff [path]`, `add <path…>|.`,
  `commit -m "msg"`, `branch [new <name>|rm <name>]`, `checkout <branch|commit>`. A bare
  **`/git commit`** (no `-m`) drafts a commit message from the staged diff for you to accept, edit,
  or cancel. The TUI header shows the current branch and a dirty marker; the session sidebar shows a
  dirty dot.
- **`/checkpoint`** — lightweight snapshots of your **conversation + workspace**: `save [label]`,
  `list`, `restore <id>` (add `-Files` or `-Chat` to restore just one; a workspace restore is
  additive), `rm <id>`. This is your undo net — `/apply` takes one automatically before it writes.
- **`/apply <instruction>`** — the model drafts a code change and you gate the write:
  1. It gathers context (files you reference with `@path`, plus the repo tree) and asks the model
     for a complete-file change-set.
  2. You see an advisory **critique**, PowerShell files are **syntax-gated** (a parse error aborts
     the whole apply), and each file is shown as a **diff**.
  3. On your **`y/N`** confirm it **auto-checkpoints** (printing the undo id), writes the files, and
     audit-logs the attempt; if the working directory is a repo it then offers to commit.
  4. **Generated code is never executed** — `/apply` only writes files.

## Tasks — the orchestrator

A **task** is a durable, resumable unit of dev work — a goal, a working directory, an ordered list
of steps, an optional verify command, and a status — persisted at
`%APPDATA%\PowerGenAI\Tasks\<safe-name>\task.json` (with an append-only audit log). At most one task
is **active** at a time. The lifecycle:

- **`/task new <name>`**, **`/task list`**, **`/task show`**, **`/task switch <name>`**,
  **`/task pause`/`resume`**, **`/task done`/`abandon`**, **`/task rm`** — create and manage tasks.
  At startup, if an in-progress (non-terminal) task exists, PowerGenAI prints a one-line **resume
  nudge** (`Task '<name>' (<done>/<total> done, <status>) - /task resume to continue.`) — purely
  informational, it never auto-activates a task. `/task resume` with no active task (e.g. after a
  restart) reattaches the most-recent open task, re-computed at command time — so it targets whatever
  open task is newest then, not necessarily the exact one the nudge named.
- **`/task edit goal <text>`** / **`/task edit verify <command>`** — change the active task's goal or
  verify command after creation. Editing the verify command **resets that task's typed `run` confirm**,
  so the next `/task verify` re-confirms before it will execute anything.
- **`/task step add <desc>`** / **`rm <n>`** / **`skip <n>`** / **`done <n>`** / **`reset <n>`** —
  hand-edit the step list (`<n>` is the 1-based step number; `rm` renumbers the remaining steps, and
  `reset` flips a `failed`/`skipped`/`done` step back to `pending`). Store-only — nothing is executed.
- **`/task plan`** — the model decomposes the active task's goal (plus the repo tree) into an
  ordered step list you approve, regenerate, or cancel. It **generates the plan; it executes
  nothing**.
- **`/task run`** — applies the next actionable step through the same gated **`/apply`** pipeline
  (generate → critique → syntax-gate → diff → your confirm → write → mark the step done), then
  stops. **`/task run all`** (or `/task run <n>`) is **guided autopilot**: it auto-advances through
  the steps, **gating every write** exactly like one-step `/task run`, and stops at the first snag.
- **`/task verify`** — runs the task's **human-authored** verify command in an isolated child
  `pwsh` — the only thing the orchestrator ever executes. It sits behind three gates
  (`POWERGENAI_ENABLE_VERIFY` off by default, a per-task `verify enable`, and a typed `run` confirm),
  is fully audited, and on failure can drive a capped, gated auto-iterate loop (the model drafts a
  fix from the redacted failure output → your `y` → re-verify).
- **In the TUI, a live task panel** shares the sidebar column - and it is an interactive cockpit.
  **Ctrl+T** cycles the sidebar to the task view, then focuses it; focused, **Up/Down** select a step,
  **Enter** runs the next actionable step, **s** skips / **r** resets the selected step, and **Esc**
  (or Ctrl+T again) backs out. **Ctrl+S** returns to the session list and **`/task panel`** toggles the
  panel; it updates live as `/task run` advances. Every cockpit key routes through the same gated
  `/task` command you would type - it adds spellings, not new capabilities.

**Governance:** the model never authors or runs the verify command — only your stored command is
ever executed, and every file write stays human-gated. PowerGenAI ships to IL5 with
`POWERGENAI_ENABLE_VERIFY` unset, so the orchestrator plans and edits (both gated) but executes
nothing.

---

## Security notes (IL5)

- **One provider layer.** Every AI call goes through provider-resolved choke points; the
  default is the internal gateway, and no endpoint constants exist outside the provider
  registry. The non-default providers are for development off-network.
- **Human-in-the-loop codegen.** `/buildfeature`, `/apply`, and `/task` never write without your
  confirmation, never execute what the model generated, and audit-log every run. The **only**
  execution capability — `/task verify` — runs a **human-authored** command in isolation and is off
  by default (`POWERGENAI_ENABLE_VERIFY` unset on IL5).
- **Native execution is human-only.** `/run` and `!` execute **only text you typed**. Model
  output is never wired into them.
- **Triage is read-only.** The `/triage-*` collectors gather and redact before anything is
  sent; nothing is modified on the host.

---

## Development

Dev tooling (tests, lint, CI) lives in the repo but is **not** part of the deployment:

```powershell
./build.ps1 -Task Bootstrap   # install Pester 6 + PSScriptAnalyzer
./build.ps1 -Task Test        # the Pester suite
./build.ps1 -Task Lint        # PSScriptAnalyzer (fails only on Error severity)
./build.ps1 -Task CI          # all of the above
./build.ps1 -Task Package     # build the IL5 deployable into dist\ (see Installation)
```

`build.ps1` re-executes itself under pwsh if launched from Windows PowerShell. The TUI's
brain (state machine, renderer math, encoders) is pure and fully unit-tested; only the thin
console/native layers require a real terminal. See `CLAUDE.md` for the rules and contributor
conventions, and `docs/architecture.md` for how each part works and why.

---

## Troubleshooting

- **"requires a minimum Windows PowerShell version of 7.6"** — you imported under 5.1; run
  `pwsh` instead.
- **TUI didn't start / "interactive mode is unavailable"** — the host lacks a real console (ISE,
  some IDE terminals) or `POWERGENAI_NOCOLOR` is set. Run headless instead:
  `Start-GenAIChat -Prompt "…"`.
- **Garbage characters at launch** — your terminal doesn't render sixel; set
  `POWERGENAI_NOSIXEL=1`.
- **"Set GENAI_API_KEY …"** — set the key, or switch providers (`/provider`).
- **`/provider openwebui` refuses** — both `POWERGENAI_OPENWEBUI_URL` and
  `POWERGENAI_OPENWEBUI_KEY` must be set.
- **`/provider claude` errors** — confirm `claude` is on PATH and logged in; first calls pay
  CLI startup (a few seconds).
- **Gateway/chat errors** — surfaced, not swallowed; 429s include the retry hint. Check
  connectivity, key, and proxy.
- **A newly built feature isn't available** — run `/reload`.
