# CLAUDE.md — PowerGenAI

PowerGenAI is a modular **PowerShell 7.6+** CLI (a Claude-Code-style REPL) for the DoD
`api.genai.mil` OpenAI-compatible gateway. Quick start: `Import-Module PowerGenAI; Start-GenAIChat`.

## Golden rules (do not violate)

1. **PowerShell 7.6+ (pwsh) only.** The manifest enforces it; import under Windows PowerShell 5.1
   fails fast. Modern syntax (`??`, `?.`, ternary) is welcome.
2. **One provider layer.** Every AI call goes through the provider-resolved choke points:
   `Invoke-GenAIRestCall`/`Invoke-GenAIStreamCall` (http) or `Invoke-GenAIClaudeTurn` (the claude
   CLI). Pass a **raw hashtable** to `-Body` — it serializes; never `ConvertTo-Json` yourself.
   No endpoint constants outside `Get-GenAIProviderRegistry`; the DEFAULT provider is the STARK
   gateway and the IL5 deployment never needs another. `/provider` switches (ollama, openwebui,
   claude) for development and testing away from IL5.
3. **Model id from `(Get-GenAIDefaultModel)`** — never hardcode a model string.
4. **Each `Public\*.ps1` self-registers** its slash command via `Register-GenAISlashCommand` at the
   bottom of the file. Functions that must survive `/reload` are declared `function global:`.
5. **IL5 governance:** `/buildfeature` keeps its human confirm-before-save gate and the append-only
   audit log (`Logs\buildfeature-audit.jsonl`); it NEVER executes generated code (validation is
   static: AST + command/parameter resolution + STARK body-schema + PS7-syntax scans, plus an
   advisory fast-model critique). Generation uses a JSON envelope when the gateway honours
   `response_format` (probed once per session, fence fallback) with temperature 0.2/max_tokens 4000;
   generated commands can be Action or Prompt type; `--example <cmd>` injects a reference command.
   `/run` and `!` execute **human-typed input only** — never pipe model output into them.
6. **File encoding:** UTF-8; BOM optional (pwsh reads BOM-less UTF-8 natively). Existing BOMs are
   harmless - do not churn them.

## Architecture

**The full component-by-component description, with the reasoning and the bugs behind each design
choice, is in [`docs/architecture.md`](docs/architecture.md). Read the relevant section there before
changing memory, distillation, recall, tasks, sessions or the TUI** - those areas carry invariants
that are not visible from the code alone. This section is the map and the rules that bind.

### Map

- `PowerGenAI.psd1` / `PowerGenAI.psm1` - manifest + loader. Dot-sources `Private\` then `Public\`;
  each Public file registers its slash command on load; exports the Public functions.
- `Private\` - internal helpers (pure where possible). `Public\` - exported commands; the REPL entry
  point is `Start-GenAIChat`.
- `Skills\<name>\SKILL.md` - built-in prompt packs, each auto-registered as a `/<name>` Prompt
  command. `Roles\*.md` - built-in personas. `Gauntlet\` - benchmark packs, data only.
- Per-user data lives under the app-data root (`Get-GenAIAppDataRoot`), never in the repo:
  `Sessions\`, `Tasks\`, `Memory\` (a git repo written by the in-repo pure-PowerShell git engine),
  `Skills\`, `Themes\`, `history.txt`.
- Request path: input -> `Get-GenAIDispatchRoute` (the ONE classifier, shared by the TUI loop and
  headless) -> local PowerShell (`!`, `/run`), a registered command, or `Invoke-GenAIChatTurn` ->
  the provider choke points (golden rule 2).
- TUI: a pure state machine (`Convert-GenAITuiEvent` -> `Update-GenAITuiState` ->
  `Get-GenAITuiFrame` -> `Get-GenAITuiRowDiff`) over thin native/render layers that need a real
  Windows console and are CI-untested. Headless: `Start-GenAIChat -Prompt` ->
  `Invoke-GenAIHeadlessChat`.

### Rules that bind (each one has cost a real bug; the story is in docs/architecture.md)

- **Names to paths.** Every by-name read AND write (sessions, tasks, audit logs, checkpoints, memory)
  goes through `Resolve-GenAISafeNamePath`. Every memory write, and every guard that decides whether
  a write is allowed, resolves through `Resolve-GenAIMemoryFilePath`, so the file a guard inspected
  is the file the write lands on. Never compare names in memory to decide a write.
- **Memory cache.** Every write path, `/reload` and `Switch-GenAISessionTo` must re-run
  `Import-GenAIMemoryStore`. If a load fails on a session switch, clear the stale state and say so -
  the previous workspace's facts must never stay in the prompt.
- **Human facts are never overwritten by a machine.** Distillation writes `Source = 'distilled'`
  unconditionally, takes its write coordinates from `Resolve-GenAIDistillTarget` VERBATIM, audits a
  machine refusal as `discarded` (never `declined`), and never logs a candidate body.
- **Recall.** The 6000-char cap has one owner (`Update-GenAIRecallBlock`). Recall never writes to a
  memory file (it runs every turn; every content change is a commit). The scorer reads the typed
  message only, never an attachment.
- **Memory history.** Every mutation commits through `Save-GenAIMemoryHistoryPoint`. The undo
  confirm and the undo itself share `Resolve-GenAIMemoryUndoTarget`.
- **Collections.** Memory helpers use plain `return @(...)` and every call site wraps in `@()`;
  `Private/GenAIGitIgnore.ps1` uses the leading-comma idiom with unwrapped call sites. Do not mix.
- **Tasks.** At most one task is `active`. Nothing in `/task` executes code except `/task verify`,
  which runs only the human-fixed `VerifyCommand` behind its three gates; the AI never authors it.
- **Working directory.** Apply a session's working dir with `Push-Location`/`Pop-Location`; never
  `Set-Location` the host.
- **Headless runs Prompt-type commands only.** Action and interactive commands are refused with a
  reason, because headless input may come from a script rather than a person.
- **The input row.** A paste never sends itself, and `!`/`/run` execute a single line only
  (`Private/GenAITuiPaste.ps1`). Do not make either one more permissive.
- **TUI.** `Get-GenAITuiBottomLayout` is the single geometry source for the bottom region. Command
  output goes through `Write-GenAIOutput`. An Esc interrupt is data, never an exception.
- **Skills** take `context` from a fixed read-only allowlist and never run arbitrary commands.
- **Byte arrays.** A git-engine function that returns a `byte[]` uses `return , $bytes`. A bare
  `return` unrolls it into an `Object[]` - same values, so tests of content pass, and a 2.4 MB pack
  then costs 250 ms per use.
- **The history budget** has one owner, `Get-GenAIHistoryBudget`. Never write a token budget
  literal on the chat path; `/context` and the trim must read the same number.
- **The system message** is built by `Get-GenAIOutboundSystemPrompt`. `Get-GenAIBasePrompt` stays
  stable for a whole day and carries no path, user name or machine name.
- **The default provider** has one reader, `Get-GenAIDefaultProvider`. A session with no provider of
  its own gets it on activation; never set `$script:genAIProvider = $null` to mean "the default".
- **The deploy boundary** is defined once, in `Get-GenAIDeployBoundary` (see the last section).

## Develop

```powershell
./build.ps1 -Task Bootstrap   # install Pester 6 + PSScriptAnalyzer (online dev/CI; outside IL5)
./build.ps1 -Task Lint        # PSScriptAnalyzer; build fails only on Error severity
./build.ps1 -Task Test        # Pester 6 suite
./build.ps1 -Task CI          # Bootstrap + Lint + Test (what the workflows run)
./build.ps1 -Task Package     # build the IL5 deployable into dist\ (zip + checksum manifest)
```

Lint is expected to print **zero** findings. The rules the project decided against are excluded in
`PSScriptAnalyzerSettings.psd1`, each with its reason; suppress a genuine one-off at its site with
`SuppressMessageAttribute` and a `Justification`, never by adding to that list. CI runs on two
runners, as separate workflows: `ci.yml` (Windows, the real target) and `ci-linux.yml` (the
container runner, which keeps a signal alive when the Windows VM is down).

`build.ps1` re-executes itself under pwsh when launched from Windows PowerShell; Bootstrap installs
Pester/PSScriptAnalyzer into pwsh's module scope.

Run a single test file (under pwsh):

```powershell
pwsh -NoProfile -Command "Import-Module Pester -MinimumVersion 6.0; Invoke-Pester -Path ./tests/Module.Tests.ps1 -Output Detailed"
```

## Test conventions

- Pester 6 (`build.ps1` requires 6.x). Reach module-private functions and inject mocks with
  `InModuleScope PowerGenAI`. **Pester 6 throws on a call that matches no `-ParameterFilter` when
  there is no default mock** - Pester 5 silently ran the real command. To mock only some calls and
  let the rest through, capture `${function:Name}` before mocking and add a default mock that
  invokes it with `@PesterBoundParameters` (see `tests/Private.MemoryUndo.Tests.ps1`).
- `build.ps1` fails on ANY non-passing Pester result, not just `FailedCount` - a failure in
  `BeforeAll`/`AfterAll`, TestDrive cleanup, or a whole container is counted separately and used to
  pass CI silently. **A test that creates a directory symlink LOOP must delete the link itself (in a
  `finally`) before its block ends**: Pester's TestDrive cleanup follows directory links on Windows,
  so a surviving loop recurses until OutOfMemory (this cost every WIN-CI run 97-590s; Linux never
  shows it). See the symlink fixture test in `tests/Private.GauntletBackend.Tests.ps1`.
- **The suite must pass in both error modes.** `build.ps1` runs it under `$ErrorActionPreference =
  'Stop'` (the script is run with `-File`, so its preference is global); a direct `Invoke-Pester`
  runs it under `'Continue'`. A bare `Write-Error`, or a cmdlet's non-terminating error, behaves
  differently in each - so run `./build.ps1 -Task CI` before calling something done, not just the
  one file, and give `Write-Error` an explicit `-ErrorAction` in a test that depends on which it is.
- **Test files share one module import.** `Import-PowerGenAIForTest` imports once per run and
  restores a snapshot of the module's script-scope variables for each later file, so a file still
  starts from fresh-import state. The copy is one level deep: a test that mutates an object INSIDE
  a module collection in place must put it back. Set `POWERGENAI_TEST_FRESH_IMPORT=1` to import
  per file again when a failure looks order-dependent.
- **Never hit the network or the real host.** Mock `Invoke-RestMethod` (for the gateway wrapper) or
  `Invoke-GenAIRestCall` (for anything above it). `tests/_helpers/TestHelpers.psm1` provides
  `Import-PowerGenAIForTest` and `New-GatewayResponse`.
- Intentionally untested: `Convert-PDFtoMD` (Word COM), `Invoke-LatencyTest` (ICMP). `Invoke-GenAIVerifyCommand`'s
  direct tests deliberately spawn a hermetic child `pwsh` (e.g. `exit 0`) — a bounded, intentional exception to
  "never hit the real host", since the isolated verify sink can't be verified any other way.
- TUI native/render/lifecycle layers are CI-untested (real console required); the TUI brain is
  pure and fully unit-tested with fake events.
- Two more bounded exceptions to "never hit the real host", both hermetic:
  `tests/Private.StreamTransport.Tests.ps1` runs the real streaming transports against a
  loopback `TcpListener` and a fake `claude` on PATH (they are built on `HttpWebRequest` and
  `Diagnostics.Process`, which cannot be mocked), and `tests/Build.Package.Tests.ps1` runs
  `build.ps1 -Task Package`, which imports the staged module in a child pwsh.
- **`"$name?"` does not print `$name`.** `?` is a legal variable-name character in PowerShell 7,
  so that reads a variable called `name?`. Write `"${name}?"`. Two confirm prompts shipped with
  the word missing; `tests/Tests.Hygiene.Tests.ps1` now fails on any such variable.

## Keep the README current

`README.md`'s command reference and config table are user-facing and MUST track the code. When you
add, rename, or remove a slash command (`Register-GenAISlashCommand`) or a user-facing env var,
update `README.md` in the **same change** — including the Highlights list and the two feature
sections (Git/checkpoints/`/apply`, Tasks) when it's a headline feature.
`tests/Docs.ReadmeCoverage.Tests.ps1` fails CI if a command registered under `Public\` has no README
entry (env vars are convention, not enforced). `README.md` is dev-only (not in the IL5 deploy
subset), so a docs-only change needs no redeploy.

`Get-GenAIPowerShellTrap` is the shared static analyzer for run-time traps that PARSE cleanly, so
the syntax gate and command/parameter resolution are both blind to them. Seven rules, every one
found by watching a model actually produce it during the spec gauntlet, not invented from a style
guide: `[ref]` to a `$null`-initialised variable (overload resolution uses the ref variable's
CURRENT type); `0..($x.Length - 2)` (counts DOWN on a one-element collection, so a "pop" GROWS the
array and a recursion guard never unwinds); `Split-Path -LiteralPath` with `-Leaf`/`-Parent`;
unresolvable type literals (`LinkedHashSet` is Java); a loop variable case-colliding with a
parameter (PowerShell names are case-INSENSITIVE, so it destroys the parameter); `'Stop'` preference
plus a bare `Write-Error` before `exit` (the Write-Error terminates first, so the process returns 1);
and `[Console]::Error/Out` writes (invisible to redirection). Consumed by `Test-GenAIFeatureBody`
(/buildfeature review screen) and `Test-GenAIApplyPowerShell` (/apply and /task run, surfaced BEFORE
the diff so they inform the confirm). **Warnings, never refusals** - each is a heuristic, and
blocking a human on a heuristic is worse than telling them what to look at; it also returns nothing
when the source fails to parse, so one failure is never reported twice in different words. Tests are
bidirectional per rule: a detector that never fires would pass a one-sided suite.

## Profiles

`Get-GenAIProfile` resolves `$POWERGENAI_PROFILE` into capability flags; **`il5` is the default and
anything unrecognised resolves to it** (a typo must never grant relaxations). `open` relaxes ONLY
accreditation artifacts - `ExpectScriptAnalyzer` (warn when missing rather than assume absent),
`AllowUnsandboxedOnWindows` (the gauntlet's dev backend, which still needs its own opt-in),
`AuditRequired` (`POWERGENAI_NO_AUDIT` is honoured only here - a control an env var can switch off
is not a control), `EnforceDeployBoundary`. The operator-protecting invariants
(`RequireWriteConfirm`, `NeverExecuteModelOutput`, `RequireStaticPreflight`, `ProtectHumanMemory`)
are `$true` in BOTH profiles and carried as flags on purpose, so a future change has to argue with
them explicitly instead of drifting; `tests/Private.Profile.Tests.ps1` asserts it. `/doctor` prints
the active profile and what it changed.

## Deploy boundary (IL5)

Only these ship to an IL5 box: `PowerGenAI.psd1`, `PowerGenAI.psm1`, `Public\`, `Private\`, `Skills\`
(the built-in SKILL.md prompt packs), `Gauntlet\` (prompt-tuning benchmark packs - **data only**, never
code, so a pack can never widen the trust surface), `Roles\` (built-in persona roles). Everything else (`build.ps1`,
`tests/`, `.forgejo/`, `PSScriptAnalyzerSettings.psd1`, `docs/`, `CLAUDE.md`) is **dev-only** and must
not be copied to the deployment target. `Get-GenAIDeployBoundary` is the single definition of that list:
`build.ps1 -Task Package` builds from it, `/doctor` checks against it, and a new top-level item in
the repository must be added to its `Ship` or `DevOnly` list or the suite fails.
