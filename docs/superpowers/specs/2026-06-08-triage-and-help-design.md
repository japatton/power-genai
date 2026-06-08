# PowerGenAI — Host-Triage Bundle + Per-Command Help Design

**Date:** 2026-06-08
**Status:** Authored autonomously (user delegated) — pending review
**Branch:** `triage-and-help` (off main, after the REPL-enhancements merge)

Adds AI-assisted host-triage slash commands (local read-only collection -> AI analysis) plus a
`/man` per-command help. Same conventions: PS 5.1; pure logic in tested Private helpers; system
collectors are thin and untested (like the Word COM / ICMP paths); everything goes through the
internal `Invoke-GenAIRestCall` (no external endpoints).

## Shared safeguards (Private, tested)

- `Protect-GenAISensitiveText -Text` — redacts likely secrets before anything is sent to the gateway:
  `password=/pwd=/token=/secret=/apikey=/client_secret=` values and `Bearer <token>` become
  `[REDACTED]`. Applied to command lines and config-ish text.
- `ConvertTo-GenAITriagePrompt -Title -Instruction -Rows -MaxChars` — formats collected rows as a
  text table, runs the redactor over it, caps it to `MaxChars` (with a truncation note so we never
  blow the context window), and wraps it with the title + analysis instruction. Pure; returns the
  prompt string.

## Triage commands (Type 'Prompt' — they return a prompt that the REPL streams + colorizes)

Each collects locally (read-only), builds a prompt via `ConvertTo-GenAITriagePrompt`, and returns it;
the dispatcher sends it through the normal (now streaming, colorized, history-bounded) AI flow.

- **`/triage-processes`** — `Win32_Process` (name, PID, exe path, parent, cmdline) + Authenticode
  signature. AI flags unsigned bins in system dirs, name masquerading, exes in temp/user dirs, odd
  parents, LOLBins.
- **`/triage-services`** — `Win32_Service` (binary path, start mode, run-as account). AI flags
  unquoted paths, services from temp/user dirs, non-standard accounts.
- **`/triage-connections`** — `Get-NetTCPConnection` + owning process (fallback `netstat -ano`). AI
  flags suspicious listeners/outbound, process-port mismatches.
- **`/triage-persistence`** — Run/RunOnce keys (HKLM + HKCU) and Startup folders. AI assesses
  autostart entries for persistence techniques.

## `/vet-command` (Type 'Prompt')

Returns a prompt asking the AI to explain a pasted command and assess its risk **without running
it** (the safe complement to `/run`). The command text is redacted via `Protect-GenAISensitiveText`
before sending.

## `/man <command>` (Type 'Action', local only — no AI)

Shows a registered command's comment-based help.
- `Get-GenAIActionFunction -Action <scriptblock>` (Private, tested) — AST-extracts the backing
  function name from a command's Action scriptblock (the first CommandAst that resolves to a
  Function, stripping a `global:` prefix). Returns `$null` for commands with no backing function
  (e.g. `/clear`).
- `Show-GenAICommandHelp` (Public) + `/man`: looks the command up in the registry, resolves its
  function, and prints `Get-Help <fn> -Full`. Falls back to the one-line description when there is
  no backing function. (Confirmed: `Get-Help` surfaces the CBH of both module functions and
  `/buildfeature`-generated `function global:` commands.)

## Safeguards / notes
- **Data egress:** these send host telemetry to the gateway — fine for the internal accredited
  gateway, but secrets are redacted and payloads capped. All collection is **read-only**.
- **Testability:** pure helpers (`Protect-GenAISensitiveText`, `ConvertTo-GenAITriagePrompt`,
  `Get-GenAIActionFunction`) are unit-tested; the system collectors are thin and untested in CI
  (documented), consistent with `Convert-PDFtoMD` / `Invoke-LatencyTest`.

## Out of scope (YAGNI)
Threat-intel lookups (no external endpoints), historical baselining, auto-remediation. Read-only
triage only.

## Success criteria
`./build.ps1 -Task CI` green; new pure helpers unit-tested; all new commands register and appear in
`/help`; `/man <cmd>` renders CBH for commands that have a backing function.
