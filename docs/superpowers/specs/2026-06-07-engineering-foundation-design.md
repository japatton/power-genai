# PowerGenAI — Engineering Foundation Design

**Date:** 2026-06-07
**Status:** Approved (pending written-spec review)
**Author:** Jason Patton (with Claude)

## 1. Goal

PowerGenAI currently has high-quality product code but **no engineering scaffolding** — no
tests, no linting, no CI, no `CLAUDE.md`. This effort establishes that foundation so future
development can iterate safely:

1. A `build.ps1` single entry point (bootstrap / lint / test / ci).
2. A Pester 5 test suite targeting the highest-risk logic, including a hermetic
   `/buildfeature` end-to-end test.
3. PSScriptAnalyzer linting tuned for this console module.
4. A Forgejo Actions workflow that calls `build.ps1`.
5. A `CLAUDE.md` capturing the conventions and constraints.
6. Two small, behavior-preserving testability refactors (extract pure helpers).

This is the **"engineering foundation"** track chosen from the broader analysis; product
features (streaming, history management, new commands) are out of scope here.

## 2. Context & constraints

- **Module:** Windows **PowerShell 5.1** only. No PS7 syntax anywhere (`??`, ternary,
  `ForEach-Object -Parallel`, etc.).
- **Runtime/deployment target is IL5** (potentially air-gapped). The IL5 constraints that
  must remain intact in the *module*: all AI calls go through `Invoke-GenAIRestCall`
  (single gateway, no external endpoints); `/buildfeature` keeps its human confirm-before-save
  gate and audit log; `/run` / `!` execute human-typed input only (never model output).
- **Development & CI run outside IL5 with unrestricted internet.** Therefore the test/lint
  tooling MAY install modules from the PowerShell Gallery. This is a tooling decision only —
  it does not relax any runtime constraint of the shipped module.
- **Remote:** self-hosted **Forgejo** (`forgejo.homelab.jp-labs.net`), not GitHub. CI uses
  **Forgejo Actions** (GitHub-Actions-compatible YAML).
- **Installed today:** Pester **3.4.0** (ships with Windows), **no** PSScriptAnalyzer. We will
  install Pester **5.x** and PSScriptAnalyzer via bootstrap.
- **Faithful testing requires a Windows runner** — `Convert-PDFtoMD` (Word COM),
  `Read-GenAILine` (`$Host.UI.RawUI`), and `Invoke-LatencyTest` (.NET Ping) are
  Windows-specific. Most homelab Forgejo runners are Linux/Docker, so CI may stay dormant
  until a Windows runner is registered; the local `build.ps1` is the primary mechanism.

## 3. Decisions (resolved during brainstorming)

| Decision | Choice |
|---|---|
| Test/lint dependency strategy | **Install Pester 5 + PSScriptAnalyzer** from the Gallery (dev/CI is online) |
| CI wiring | **`build.ps1` as single source of truth + a thin Forgejo workflow** that calls it |
| Test depth (first pass) | **Approach A** — harness + high-value units, **plus `/buildfeature` E2E** |
| Testability refactor | **Option 1** — extract two pure private helpers |
| Lint gating | Fail CI on **Error** severity; surface **Warning**; exclude/suppress intentional rules |
| Coverage gating | Generate coverage, **do not gate** on a percentage (this pass) |

## 4. Repository layout

The deployed IL5 artifact is **only** `PowerGenAI.psd1`, `PowerGenAI.psm1`, `Public\`,
`Private\`. Everything else is committed but **dev-only** (never copied to an IL5 box):

```
power-genai/
  PowerGenAI.psd1                    ┐
  PowerGenAI.psm1                    │  shipped module (deploy = copy these four)
  Public/                           │
  Private/                          ┘
  build.ps1                          ← single entry point: -Task Bootstrap|Lint|Test|CI
  PSScriptAnalyzerSettings.psd1      ← lint configuration
  tests/
    _helpers/TestHelpers.psm1        ← Import-Module wrapper + canned-response builder
    Module.Tests.ps1                 ← import / export / slash-registration smoke + /reload
    Private.InvokeGenAIRestCall.Tests.ps1
    Private.TestGenAIFeatureBody.Tests.ps1   ← AST-rule units (via extracted helper)
    Private.GetGenAICommonPrefix.Tests.ps1   ← LCP units (via extracted helper)
    Private.FormatAIResponse.Tests.ps1
    Private.RegisterGenAISlashCommand.Tests.ps1
    Public.StartGenAIChat.Tests.ps1          ← dispatcher / REPL routing (integration)
    Public.NewGenAIFeature.Tests.ps1         ← /buildfeature end-to-end
    Public.Misc.Tests.ps1                    ← cheap units for the small commands
  .forgejo/workflows/ci.yml          ← thin wrapper: powershell.exe -File build.ps1 -Task CI
  CLAUDE.md
  docs/superpowers/specs/2026-06-07-engineering-foundation-design.md
```

The deploy boundary is documented in `CLAUDE.md`. (Test-file grouping above is indicative;
the implementation plan may split/merge files for clarity.)

## 5. Components

### 5.1 `build.ps1`

A single `-Task` parameter with `ValidateSet('Bootstrap','Lint','Test','CI')`, default `CI`.
Sets `$ErrorActionPreference = 'Stop'` and returns correct process exit codes.

- **Bootstrap** — ensure the NuGet package provider is present and PSGallery is trusted, then
  `Install-Module Pester -MinimumVersion 5.5 -Scope CurrentUser -Force` and
  `Install-Module PSScriptAnalyzer -Scope CurrentUser -Force` **only if** a suitable version is
  not already present. Idempotent; safe to re-run.
- **Lint** — run `Invoke-ScriptAnalyzer -Settings .\PSScriptAnalyzerSettings.psd1` over the
  module source and tooling: `Public\`, `Private\`, and the root-level scripts (`*.psm1`,
  `build.ps1`). **`tests/` is excluded** from linting to avoid false positives on Pester idioms
  (mock scriptblocks, assigned-but-unused fixture vars). **Exit non-zero if any result has
  severity `Error`.** Print `Warning` results without failing.
- **Test** — construct a Pester 5 `[PesterConfiguration]`: `Run.Path = ./tests`,
  `Run.Exit = $true`, `TestResult` enabled (NUnit XML to `./testResults.xml`),
  `CodeCoverage` enabled over `Public/*.ps1` + `Private/*.ps1` (report only, no threshold).
  Import Pester 5 explicitly (`Import-Module Pester -MinimumVersion 5.0`) so the 3.4 shipped
  version is not used.
- **CI** — run Bootstrap, then Lint, then Test; any failure produces a non-zero exit.

`build.ps1` is invoked identically by a developer and by the Forgejo workflow — no logic is
duplicated in YAML.

### 5.2 `PSScriptAnalyzerSettings.psd1`

- `Severity = @('Error','Warning')` for reporting; **CI gates on `Error` only** (enforced in
  `build.ps1`, not the settings file).
- `ExcludeRules` (global): **`PSAvoidUsingWriteHost`** — this is an interactive console REPL;
  `Write-Host` is the correct, pervasive output mechanism.
- **Inline suppression** (not global) for **`PSAvoidUsingInvokeExpression`** in
  `Invoke-GenAINativeCommand` via
  `[Diagnostics.CodeAnalysis.SuppressMessageAttribute]('PSAvoidUsingInvokeExpression','')`
  with a justification comment — the `/run` design is intentional and human-only.
- Additional intentional findings (e.g. unapproved-verb / ShouldProcess noise) are addressed as
  they surface, **preferring narrow inline suppression with justification** over broad excludes.

### 5.3 Testability refactors (Option 1, behavior-preserving)

**(a) `Private\Test-GenAIFeatureBody.ps1`** — extract the parse-assemble-validate logic from
`New-GenAIFeature` (current lines ~164–313) into a pure function:

- **Input:** `[string]$AiText`, `[string]$FeatureName`, `[string]$Description`,
  `[string[]]$ExistingCommands` (the registry keys, passed in to keep the helper pure).
- **Output:** a `[pscustomobject]` with
  `Command`, `Description`, `DescEscaped`, `FullCode`, `Issues` (string[]),
  `Warnings` (string[]), `WillOverwrite` (bool).
- **Behavior (unchanged):** extract `COMMAND:` with fallback derived from `FeatureName`;
  sanitize; suffix reserved names (`help/exit/quit/clear/reload/buildfeature`); extract
  `DESCRIPTION:` with fallback; take the **longest** fenced code block; strip echoed
  COMMAND/DESCRIPTION lines; anti-drift regex checks (no `function`, no
  `Register-GenAISlashCommand`, no `[CmdletBinding()]`); assemble `$FullCode`; AST parse;
  external-URL check over string literals; `Invoke-GenAIRestCall` parameter check; `@args`
  check; hardcoded-model **warning**. The cosmetic generated-on date in the help header may
  call `Get-Date` directly (tests assert structure, not the date).

`New-GenAIFeature` becomes the **orchestrator**: resolve paths (unchanged `Get-Module
ModuleBase` logic), read the function name, then loop { call gateway (transport-failure
handling unchanged) → `$v = Test-GenAIFeatureBody ...` → if `$v.Issues` append retry prompt and
continue → else preview `$v.FullCode`, confirm gate, save, audit }. The audit record is built
from `$v`. **No external behavior changes.**

**(b) `Private\Get-GenAICommonPrefix.ps1`** — extract the longest-common-prefix loop from
`Read-GenAILine` (current lines ~80–87):

- **Input:** `[string[]]$Items`.
- **Output:** the longest common prefix, compared case-insensitively but **preserving the first
  item's casing** (matches current behavior). Empty/single-item inputs handled.

`Read-GenAILine`'s Tab handler calls `Get-GenAICommonPrefix $hits` instead of the inline loop.
The hit-filtering (`Where-Object StartsWith`) stays inline.

Both helpers are dot-sourced by `PowerGenAI.psm1` like every other `Private\*.ps1` and are
picked up by `/reload` automatically.

### 5.4 Test harness conventions (Pester 5)

- `tests/_helpers/TestHelpers.psm1` exports: `Import-PowerGenAIForTest` (does
  `Import-Module <repo>\PowerGenAI.psd1 -Force`) and `New-GatewayResponse -Content <string>`
  (builds the `[pscustomobject]@{ choices = @(@{ message = @{ content = $Content } }) }` shape
  the real gateway returns).
- Reach module-private functions and inject mocks with **`-ModuleName PowerGenAI`** /
  `InModuleScope PowerGenAI`.
- **No test touches the network or the real host.** Gateway tests mock `Invoke-RestMethod`;
  everything above the wrapper mocks `Invoke-GenAIRestCall`.

### 5.5 Test coverage map

**Covered:**

- **`Invoke-GenAIRestCall`** (`Invoke-RestMethod` mocked): throws with no key; `GENAI_API_KEY`
  used first, `GEMINI_API_KEY` fallback; TLS 1.2 set; POST serializes the hashtable body to
  JSON (capture and assert the `-Body` argument); GET path uses no body.
- **`Test-GenAIFeatureBody`** (pure units): one test per validation rule — clean body passes;
  `function`/`Register-…`/`[CmdletBinding()]` rejected; external URL rejected; bad
  `Invoke-GenAIRestCall` parameter rejected; `@args` rejected; hardcoded model → warning (not
  error); COMMAND/DESCRIPTION extraction + fallbacks; reserved-name suffixing; longest-block
  selection; `WillOverwrite` true when the command already exists.
- **`Get-GenAICommonPrefix`** (pure units): common prefix found; case-insensitive match with
  first-item casing preserved; no common prefix → empty; single item; empty input.
- **`Start-GenAIChat` dispatcher/REPL routing** (integration): mock `Read-GenAILine` to return a
  scripted input sequence ending in `/exit`; mock `Invoke-GenAIRestCall`,
  `Invoke-GenAINativeCommand`, `Clear-Host`, and `Write-Host`. Assert: `!cmd` → native path;
  `/models` → action runs; plain text → gateway called and history grows by two turns;
  a thrown gateway call → history is **not** poisoned (no dangling user turn); unknown `/foo`
  → handled. A scripted-input queue that throws when exhausted guards against an infinite loop.
- **`Register-GenAISlashCommand`**: stores entry keyed by name; default `Type='Action'`;
  `ValidateSet` rejects bad types; re-register overwrites.
- **`Format-AIResponse`** (`Write-Host` mocked): fence → DarkGray, in-code → Cyan, heading →
  Yellow, bold → White, plain → Gray.
- **`/buildfeature` E2E** — see 5.6.
- **Small commands** (`Public.Misc.Tests.ps1`): `Invoke-GenAINativeCommand` (runs typed
  expression; empty → usage); `Invoke-GenAIQuery` (builds body w/ default model, calls
  formatter — both mocked); `Set-GenAIContext` (appends a `system` turn); `Get-GenAICodeReview`
  / `Invoke-GenAIWebResearch` (Type `Prompt`, prompt-string construction; missing file throws);
  `Get-GenAIModels` (prints `data` rows — gateway mocked).
- **Module smoke**: imports cleanly; exports the expected Public functions; the expected slash
  commands are registered after import; `/reload` (`Invoke-GenAIHotReload`) clears the registry
  and re-registers from disk. The `/reload` test uses the **real** imported module — reload only
  reads and re-sources `*.ps1` (it writes nothing), so the real `ModuleBase` is safe and a temp
  one would be empty. (The temp-`ModuleBase` `Get-Module` mock is used only by the
  `/buildfeature` E2E in 5.6, which *writes* files.)

**Deliberately deferred (documented as untested in CLAUDE.md):**

- `Convert-PDFtoMD` — Word COM automation (beyond "no PDFs → warning", which would still spin up
  Word, so skipped in CI).
- `Invoke-LatencyTest` — real ICMP; at most param-validation (`Count` 1–100) is checked.
- `Get-FileContent` — FS aggregation; **optional** nice-to-have (temp-dir based) if cheap.

### 5.6 `/buildfeature` end-to-end test

Hermetic, mock-driven:

- Mock `Get-Module PowerGenAI` (in module scope) to return an object whose `ModuleBase` is a
  **temp directory** (with a `Public\` subfolder pre-created) — generated files and
  `Logs\buildfeature-audit.jsonl` land there, never in the real `Public\`.
- Mock `Invoke-GenAIRestCall` to return scripted responses (via `New-GatewayResponse`).
- Mock `Read-Host` for the function-name prompt and the `y/N` confirm (filter on the prompt
  text so the two calls are distinguishable).

Scenarios:

1. **Happy path** — valid body, confirm `y` ⇒ a `.ps1` is written under temp `Public\`, the file
   parses without errors, and a JSONL audit record with `decision=saved` is appended.
2. **Abort** — confirm `n` ⇒ no file written; audit record `decision=aborted`.
3. **Retry-on-bad-code** — first scripted response violates a rule (e.g. declares a `function`
   or calls an external URL), second is clean ⇒ asserts the validator flagged attempt 1 and the
   retry produced a saved feature.
4. **Audit always written** — even when generation fails, an audit record is appended.

### 5.7 Forgejo workflow — `.forgejo/workflows/ci.yml`

- Triggers: `push` and `pull_request` to `main`.
- `runs-on: windows` (a label that must map to a registered **Windows** runner).
- Steps: checkout; one real step — `powershell.exe -ExecutionPolicy Bypass -File build.ps1
  -Task CI` (Windows PowerShell **5.1**, not `pwsh`); upload `testResults.xml` as an artifact.
- A comment documents that the workflow needs a Windows Forgejo Actions runner and stays
  dormant otherwise; the local `build.ps1` is the primary path until then.

### 5.8 `CLAUDE.md`

High-signal, concise. Sections:

- What the project is (PS 5.1 CLI for `api.genai.mil`).
- The four conventions (single gateway via `Invoke-GenAIRestCall` with a raw hashtable body;
  model from `(Get-GenAIDefaultModel)`; each `Public\*.ps1` self-registers its slash command;
  reload-surviving functions are `function global:`).
- IL5 runtime constraints (no external endpoints; `/buildfeature` confirm + audit;
  `/run`/`!` human-input only).
- PS-5.1-only rule.
- How to develop: `./build.ps1 -Task Bootstrap|Lint|Test|CI`.
- Test conventions (`InModuleScope`/`-ModuleName`; mock `Invoke-RestMethod` or
  `Invoke-GenAIRestCall`; never hit the network; what is intentionally untested).
- **Deploy boundary**: only `.psd1`, `.psm1`, `Public\`, `Private\` ship to IL5.

## 6. Out of scope (YAGNI for this pass)

- Product features: streaming responses, conversation-history trimming/summarization, command
  history / arrow-key editing, `/model` switcher, transcripts.
- Fixing runtime observations surfaced in analysis (unbounded history, `Invoke-GenAIQuery` null
  guard, etc.) — a separate track; tests may *surface* such issues, handled as found.
- Word COM / ICMP testing; code-coverage percentage gating; git pre-commit/pre-push hooks
  (may be added later).

## 7. Success criteria / acceptance

1. `./build.ps1 -Task CI` completes locally with exit code 0: bootstrap installs/confirms deps,
   lint reports no `Error`s, all Pester tests pass.
2. The two extracted helpers are behavior-preserving — existing `/buildfeature` and Tab-completion
   behavior is unchanged, verified by the E2E and LCP tests.
3. `tests/` covers everything in 5.5 "Covered"; deferred items are documented.
4. `.forgejo/workflows/ci.yml` is valid and invokes `build.ps1 -Task CI`.
5. `CLAUDE.md` exists and documents conventions, constraints, dev workflow, and the deploy
   boundary.
6. No change to the shipped module's runtime behavior or its IL5 guarantees.

## 8. Risks & mitigations

- **No Windows runner** ⇒ CI dormant. *Mitigation:* `build.ps1` runs locally; workflow is ready
  for when a runner is registered.
- **Pester 5 mocking of built-ins** (`Read-Host`, `Get-Module`, `Set-Content`) requires correct
  module-scope injection. *Mitigation:* standardize on `-ModuleName PowerGenAI` and document the
  pattern in `TestHelpers.psm1`.
- **`$Host.UI.RawUI.WindowSize` access** in `Start-GenAIChat` may be unreliable under a
  non-interactive CI host. *Mitigation:* the code already guards `-gt 0 → else 80`; mock the
  access if it proves flaky.
- **REPL test infinite loop** if the scripted input is mis-sequenced. *Mitigation:* the mocked
  `Read-GenAILine` queue throws when exhausted, failing fast instead of hanging.
- **Refactor regression risk.** *Mitigation:* extractions are mechanical and behavior-preserving;
  the E2E + unit tests are written to pin current behavior.
