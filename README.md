# PowerGenAI

A modular **PowerShell 7.6+** AI assistant — a Claude-Code-style chat client that runs as a
full-screen **TUI** in your terminal. Built for the DoD **`api.genai.mil`** gateway (the
default backend), with switchable providers for working away from IL5: local **Ollama**,
self-hosted **OpenWebUI**, and the **Claude Code CLI**.

You get streaming chat with colorized markdown, mouse-driven scrollback and selection, slash
commands with Tab-completion, persona roles, per-directory standing instructions, file
attachments, a host-triage toolkit, prompt-pack skills, and an AI-assisted **`/buildfeature`**
command that writes new commands for you under a human confirm gate.

> The name is intentionally vendor-neutral: genai.mil onboards models from multiple vendors,
> so the tooling is branded **PowerGenAI** rather than to any single model family.

---

## Highlights

- **Full-screen TUI by default** — persistent header (model, provider, stream/JSON badges,
  token totals, last-turn timing), 5000-line scrollback (mouse wheel, PgUp/PgDn,
  Ctrl+Home/End), drag-selection with Ctrl+C copy, a pixel-art robot mascot (sixel), a
  thinking spinner, and a gradient shimmer on launch. (Hosts without a real console fall back to
  the now-deprecated `/classic` line mode automatically.)
- **Themeable colors** — a semantic-role color model drives markdown, glyphs, tables, chrome, and
  the banner accent; switch with `/theme` or `POWERGENAI_THEME` (built-ins + user JSON themes).
- **Token-by-token streaming** with colorized markdown, and a buffered fallback when the
  gateway can't stream.
- **Multi-provider** — `stark` (the DoD gateway, default), `ollama`, `openwebui`, and
  `claude` (shells out to your logged-in Claude Code CLI in pure-chat mode).
- **Personas & context** — `/role` presets, `POWERGENAI.md` standing instructions (global +
  per-directory), `/context` for ad-hoc memory, `/attach` for one-shot file context.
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
  Built-ins: `/code-review`, `/commit-msg`, `/readme`.
- **`/buildfeature`** — the model writes a new command; static validation (AST, command and
  parameter resolution, schema checks) plus a fast-model critique review it; **you** approve
  before anything is saved, and every run is audit-logged. Generated code is never executed
  by the pipeline.

---

## Requirements

- **PowerShell 7.6+** (`pwsh`). The manifest enforces it — importing under Windows
  PowerShell 5.1 fails fast. Install with `winget install Microsoft.PowerShell`.
- **Windows Terminal** recommended (the TUI's mouse, truecolor, and sixel features key off
  it). Any console works; limited hosts get classic line mode.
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
       Roles\
   ```

   Those six items are the complete deployment — nothing else from the repo is needed on a
   target box.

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
| `GENAI_FAST_MODEL` | Cheap/fast model id used for `/buildfeature`'s advisory critique |
| `POWERGENAI_PROVIDER` | Startup provider: `stark` (default), `ollama`, `openwebui`, `claude` |
| `POWERGENAI_OLLAMA_URL` | Ollama base URL (default `http://localhost:11434`) |
| `POWERGENAI_OPENWEBUI_URL` / `POWERGENAI_OPENWEBUI_KEY` | OpenWebUI base URL + API key (both required for that provider) |
| `POWERGENAI_NOCOLOR` | Plain-text mode (also disables the TUI) |
| `POWERGENAI_NOANIM` | Disable the spinner and shimmer animations |
| `POWERGENAI_NOSIXEL` | Disable the sixel mascot (use if your terminal prints garbage at launch) |
| `POWERGENAI_THEME` | Startup color theme: `default`, `mono`, `high-contrast`, `nord`, `solarized-dark`, or a user theme name |

**Default model:** lives in exactly one place — `Private\Get-GenAIDefaultModel.ps1`. Switch
models per-session with `/model <id>`.

---

## Using it

Type a message to chat; the reply streams in. Type `/help` (or `?`) for the command list.
Prefix a line with **`!`** to run native PowerShell, or **`#`** to remember the rest of the line as
standing context. End a line with **`\`** to continue it on the next line. **Up/Down** recalls input
history (persisted across sessions); **Ctrl+R** reverse-searches it; **Tab** completes `/commands`.

Typing **`/`** opens a live command dropdown, and typing **`@`** opens a file-path dropdown
(arrow keys to move, Tab/Enter to accept, Esc to dismiss; directories drill in).

**In the TUI:** scroll with the mouse wheel / PgUp / PgDn / Ctrl+Home / Ctrl+End; drag to
select text and **Ctrl+C** to copy it (Shift+drag for the terminal's native selection);
Ctrl+C with nothing selected clears the input line. `/classic` drops to line mode for the
session; `Start-GenAIChat -Classic` starts there.

### Command reference

**Session & UI**

| Command | What it does |
|---|---|
| `/help`, `?` | List all commands |
| `/exit`, `/quit` | End the session |
| `/session [list\|new\|switch\|rename\|rm\|pin]` | List, create, or switch sessions/workspaces (see **Sessions / workspaces**) |
| `/clear` | Wipe the conversation history |
| `/classic` | Drop from the TUI to plain line mode *(deprecated; will be removed in a future version)* |
| `/copy` | Copy the last AI reply to the clipboard |
| `/stream` | Toggle token streaming |
| `/theme [name]` | Show or switch the color theme (`default`, `mono`, `high-contrast`, `nord`, `solarized-dark`, + user themes) |
| `/tokens` | Toggle per-reply token usage display |
| `/usage`, `/cost` | Show the session token ledger (`/cost` adds a pricing note) |
| `/doctor` | Offline environment health check |
| `/init` | Scaffold a `POWERGENAI.md` standing-instructions file in the current directory |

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

> Persistence lives in **sessions** — see the `/session …` row under **Session & UI** and the
> **Sessions / workspaces** section below.

**Personas & context**

| Command | What it does |
|---|---|
| `/role [name\|none]` | List, activate, or clear a persona (built-ins: `ops-analyst`, `ps-engineer`) |
| `/context [text]` | Add a standing note, or with no text show the context-window meter |
| `/attach [path\|clear]` | Stage a file (≤200KB) to send with your next message |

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
| `/run <command>`, `!<command>` | Run native PowerShell locally |

**Extending**

| Command | What it does |
|---|---|
| `/skills` | List installed skills |
| `/code-review`, `/commit-msg`, `/readme` | Built-in skills (git/repo-aware prompts) |
| `/buildfeature <description>` | Have the model build a new command (human-gated) |
| `/reload` | Hot-reload all features without restarting |

### Headless / scripting

Run a single turn non-interactively (no banner, TUI, or REPL) and write the result to the pipeline:

```powershell
Start-GenAIChat -Prompt 'Summarize TLS 1.3 in two sentences.'                    # plain text
Start-GenAIChat -Prompt 'List three IL5 logging tips' -OutputFormat markdown      # markdown
Start-GenAIChat -Prompt 'What is STIG?' -OutputFormat json                         # { model, reply, usage, ok }
```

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
default. `/buildfeature` requires an HTTP provider.

## Sessions / workspaces

A **session** binds a conversation plus its settings (model, role, provider) to a working
directory you choose — like a project workspace. Sessions are PowerGenAI's single persistence
mechanism; they live in a central registry at
`%APPDATA%\PowerGenAI\Sessions\<safe-name>\session.json`. Conversations saved under the old
`/save` store are **migrated into sessions automatically** the first time you launch.

- **`/session`** (or `/session list`) lists sessions, newest-used first (pinned ones float to
  the top); the active one is marked `*`.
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

- **Roles** are markdown files whose body becomes a standing system prompt: built-ins live in
  `Roles\`, yours go in `%APPDATA%\PowerGenAI\Roles\<name>.md` (an optional `---` frontmatter
  block can carry a `description:`). The active role is persisted with the session (restored on
  `/session switch`).
- **`POWERGENAI.md`** holds standing instructions loaded at startup: a global file at
  `%APPDATA%\PowerGenAI\POWERGENAI.md` plus one in the directory where you launch — per-host
  or per-project facts the model should always know.
- Both compose into a system prompt that is sent with every turn but never trimmed and never
  stored in your history.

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

> The `/classic` line mode is **deprecated** and will be removed in a future version — the TUI is
> the supported interface.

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

## Security notes (IL5)

- **One provider layer.** Every AI call goes through provider-resolved choke points; the
  default is the internal gateway, and no endpoint constants exist outside the provider
  registry. The non-default providers are for development off-network.
- **Human-in-the-loop codegen.** `/buildfeature` never writes without your confirmation,
  never executes what it generated, and audit-logs every run.
- **Native execution is human-only.** `/run` and `!` execute **only text you typed**. Model
  output is never wired into them.
- **Triage is read-only.** The `/triage-*` collectors gather and redact before anything is
  sent; nothing is modified on the host.

---

## Development

Dev tooling (tests, lint, CI) lives in the repo but is **not** part of the deployment:

```powershell
./build.ps1 -Task Bootstrap   # install Pester 5 + PSScriptAnalyzer
./build.ps1 -Task Test        # the Pester suite
./build.ps1 -Task Lint        # PSScriptAnalyzer (fails only on Error severity)
./build.ps1 -Task CI          # all of the above
```

`build.ps1` re-executes itself under pwsh if launched from Windows PowerShell. The TUI's
brain (state machine, renderer math, encoders) is pure and fully unit-tested; only the thin
console/native layers require a real terminal. See `CLAUDE.md` for architecture and
contributor conventions.

---

## Troubleshooting

- **"requires a minimum Windows PowerShell version of 7.6"** — you imported under 5.1; run
  `pwsh` instead.
- **TUI didn't start / "using classic mode"** — the host lacks a real console (ISE, some IDE
  terminals) or `POWERGENAI_NOCOLOR` is set. Classic mode is fully functional.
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
