# PowerGenAI

A modular Windows **PowerShell 5.1** command-line assistant (Claude-Code-style REPL) for the DoD
**`api.genai.mil`** AI gateway. PowerGenAI gives you an interactive chat loop, slash commands,
tab-completion, the ability to run native PowerShell inline, and an agentic **`/buildfeature`**
command that has the model write, validate, and register brand-new commands for you.

> The name is intentionally vendor-neutral: genai.mil is onboarding models from multiple vendors,
> so the tooling is branded **PowerGenAI** / **GenAI** rather than to any single model family.

---

## Requirements

- **Windows PowerShell 5.1** (the module is 5.1-only — no PowerShell 7 features are used).
- Network access to **`https://api.genai.mil`** and a valid API key.
- **Microsoft Word** installed — only for the `/analyze-pdfs` command (it uses Word COM to extract PDF text).

---

## Installation

1. Place the module folder — named **`PowerGenAI`** — on your module path, e.g.:

   ```
   $HOME\Documents\WindowsPowerShell\Modules\PowerGenAI\
       PowerGenAI.psd1
       PowerGenAI.psm1
       Private\
       Public\
   ```

2. Import it (by name if it's on `$env:PSModulePath`, otherwise by path):

   ```powershell
   Import-Module PowerGenAI
   # or:  Import-Module C:\path\to\PowerGenAI\PowerGenAI.psd1
   ```

> The folder **must** be named `PowerGenAI` for `Import-Module PowerGenAI` to resolve by name.

---

## Configuration

Set your gateway API key as an environment variable:

```powershell
$env:GENAI_API_KEY = "your-key-here"          # preferred
# Legacy fallback (still honored): $env:GEMINI_API_KEY
```

`Invoke-GenAIRestCall` reads `GENAI_API_KEY` first and falls back to the older `GEMINI_API_KEY`,
so existing setups keep working during migration.

**Default model:** `gemini-3.1-pro-preview`. It lives in exactly one place — the
`Get-GenAIDefaultModel` helper. To change the model for the entire CLI, edit that one string
(`Private\Get-GenAIDefaultModel.ps1`).

---

## Quick start

```powershell
Import-Module PowerGenAI
Start-GenAIChat
```

You'll get the banner and a prompt. Type a message to chat with the model, or a slash command.
Type `/help` (or `?`) at any time.

---

## Using the REPL

- **Chat** — type anything that isn't a command; it's sent to the model with conversation history.
- **Slash commands** — start with `/` (see the table below). Type `/help` or `?` to list them.
- **Tab-completion** — start typing a command (e.g. `/mo`) and press **Tab** to complete it. With
  multiple matches, Tab fills the common prefix; press Tab again to list the options.
  *(Requires a real console — conhost or Windows Terminal. In the ISE / VS Code integrated terminal
  it falls back to a plain prompt with no completion.)*
- **Run native PowerShell** — prefix a line with **`!`** (e.g. `!Get-ChildItem`) or use **`/run`**.
- **Exit** — `/exit` or `/quit`.

### Command reference

| Command | Type | What it does |
|---|---|---|
| `/help`, `?` | built-in | List all commands |
| `/exit`, `/quit` | built-in | End the session |
| `/clear` | Action | Wipe the current conversation history |
| `/models` | Action | List models available on the gateway |
| `/context <text>` | Action | Inject a system/context message into the conversation |
| `/review <file>` | Prompt | Ask the model to review a local file |
| `/research <topic>` | Prompt | Ask the model for a structured research summary |
| `/ping <host>` | Action | Ping a host and show latency / packet loss |
| `/analyze-pdfs <folder>` | Action | Extract text from PDFs (Word COM) and summarize them |
| `/getfilecontent <folder>` | Action | Aggregate all files in a folder into one text report |
| `/run <command>` | Action | Run a native PowerShell command locally |
| `/reload` | Action | Hot-reload all features without restarting the chat |
| `/buildfeature <description>` | Action | Have the model build a new command (see below) |
| `!<command>` | prefix | Shortcut for `/run` |

**Command types:** *Action* commands run locally for display/side effects; *Prompt* commands
return a string that is sent to the model as your next turn.

### Built-in help

Every function ships with PowerShell comment-based help, so the usual tooling works:

```powershell
Get-Help Start-GenAIChat -Full
Get-Help New-GenAIFeature -Examples
Get-Help Invoke-GenAIRestCall -Parameter Body
```

---

## `/buildfeature` — agentic feature generation

`/buildfeature <description>` (function `New-GenAIFeature`) asks the model to write a new
slash-command for you, then validates and registers it:

1. You provide a description and a function name.
2. The tool sends a tightly-scoped prompt. The model writes **only the body** of the command — the
   tool deterministically supplies the `function global:` wrapper, the `param([string]$CommandInput)`
   block, and the `Register-GenAISlashCommand` call.
3. The assembled file is parsed and checked with the **PowerShell AST** (no external URLs, correct
   gateway call shape, no `@args`, etc.), retrying up to three times if there are problems.
4. You see a **numbered preview** and a **confirm-before-save** prompt. Nothing is written until you
   approve.
5. On approval the file is saved to `Public\`, and an **append-only JSONL audit record** (prompt,
   generated code, decision) is written to `Logs\buildfeature-audit.jsonl`.
6. Run **`/reload`** to activate the new command.

> **IL5 governance:** the human confirm-before-save gate and the audit log are required and must not
> be removed. Generated code calls `(Get-GenAIDefaultModel)` rather than hardcoding a model; if it
> hardcodes one anyway, the preview shows a `NOTE` warning.

---

## Architecture

```
PowerGenAI/
  PowerGenAI.psd1      Module manifest (RootModule, version, GUID, FunctionsToExport='*')
  PowerGenAI.psm1      Loader: inits the registry, dot-sources Private then Public, exports
  Private/             Internal helpers (not exported)
    Format-AIResponse.ps1        Colorizes AI output
    Get-GenAIDefaultModel.ps1    Single source of truth for the default model id
    Invoke-GenAIRestCall.ps1     The one gateway wrapper (TLS 1.2, Bearer key, JSON)
    Read-GenAILine.ps1           Console line editor with Tab-completion
    Register-GenAISlashCommand.ps1   Adds entries to the command registry
  Public/              Exported functions; each registers its own slash command on load
    Start-GenAIChat.ps1          The REPL entry point
    Get-GenAIModels.ps1          /models
    Set-GenAIContext.ps1         /context
    Get-GenAICodeReview.ps1      /review
    Invoke-GenAIWebResearch.ps1  /research
    Invoke-LatencyTest.ps1       /ping
    Convert-PDFtoMD.ps1          /analyze-pdfs
    Get-FileContent.ps1          /getfilecontent
    Invoke-GenAINativeCommand.ps1  /run + ! prefix
    Invoke-GenAIHotReload.ps1    /reload
    New-GenAIFeature.ps1         /buildfeature
    Invoke-GenAIQuery.ps1        One-off query helper (not slash-registered)
  Logs/
    buildfeature-audit.jsonl     Created on first /buildfeature run
```

- **One gateway path.** All AI calls go through `Invoke-GenAIRestCall`, which uses the OpenAI-style
  schema (`messages`/`content`) the gateway expects. Pass a **raw hashtable** to `-Body`; the wrapper
  serializes it (don't pre-`ConvertTo-Json`).
- **Dispatcher.** `Start-GenAIChat` reads input, then routes: `!`/`/run` → local PowerShell;
  `/command` → registry lookup; anything else → the model.
- **Hot-reload.** `/reload` re-sources every Private/Public file into the global scope, so edits and
  newly-built features are picked up without restarting. Generated functions are declared
  `function global:` and paths resolve from `(Get-Module PowerGenAI).ModuleBase` (which survives reload).

---

## Extending PowerGenAI

**The easy way:** `/buildfeature "describe what you want"`, review, save, `/reload`.

**By hand:** drop a `.ps1` in `Public\` that defines a `function global:Verb-Noun` and registers a
command:

```powershell
function global:Get-MyThing {
    [CmdletBinding()]
    param([string]$CommandInput)
    # ... do work; write output with Write-Host or emit objects ...
}

Register-GenAISlashCommand -Name 'mything' -Description 'Does my thing' -Type 'Action' -Action {
    param($CommandInput)
    global:Get-MyThing -CommandInput $CommandInput
}
```

Then `/reload`. If the command needs the model, call the gateway exactly like the other commands:

```powershell
$body = @{ model = (Get-GenAIDefaultModel); messages = @( @{ role = 'user'; content = $CommandInput } ) }
$response = Invoke-GenAIRestCall -Endpoint 'chat/completions' -Body $body
```

---

## Security notes (IL5)

- **No external AI endpoints.** Everything goes through the internal `api.genai.mil` gateway; calls
  to `generativelanguage.googleapis.com` or `api.openai.com` are not used (and `/buildfeature` rejects
  generated code that tries).
- **Human-in-the-loop codegen.** `/buildfeature` never writes or runs code without your confirmation,
  and every run is audit-logged.
- **Native command execution is human-only.** `/run` and `!` execute **only text you type**. Never
  wire model output into them — that would turn prompt-injection into local code execution. Commands
  run in the helper's scope, so variable/`cd` state does not persist between calls; use a real shell
  for stateful work.

---

## Troubleshooting

- **Tab-completion does nothing / prompt looks odd in ISE or VS Code:** raw key reads aren't supported
  there, so the REPL falls back to a plain prompt. Use conhost or Windows Terminal for completion.
- **"Set GENAI_API_KEY …" error:** set `$env:GENAI_API_KEY` (or legacy `$env:GEMINI_API_KEY`).
- **`/models` or chat errors:** the gateway threw — check connectivity to `api.genai.mil`, the key,
  and the proxy. Errors are surfaced, not swallowed.
- **`/analyze-pdfs` fails:** confirm Microsoft Word is installed and the folder contains `*.pdf` files.
- **A newly built feature isn't available:** run `/reload` (or re-`Import-Module -Force`).
- **PowerShell 7:** not supported — use Windows PowerShell 5.1.
