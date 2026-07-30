# Prompt-tuning gauntlet (`/gauntlet`) — Design v2

> **Status: PROTOTYPE — dispositioned 2026-07-29 (see [Disposition](#disposition-2026-07-29)).
> Approved as a prototype on an air-gapped network, not as a production-hardened capability.** This is the first component
> of PowerGenAI that would **execute code written by the model**. Every other executing capability
> (`/run`, `!`, `/task verify`) runs human-authored input only, and
> `Invoke-GenAIVerifyCommand.ps1:11` says so in as many words — so `/task verify` is not the
> precedent it looks like. Read [Security model](#security-model) before anything else.
>
> v2 (2026-07-29) supersedes v1 in place after a research round with the maintainer: checkers
> changed from scriptblocks to a **declarative assertion schema**, and the run/compare/drift
> lifecycle was designed in. v2.1 (same day, maintainer's direction): the primary containment is a
> **dedicated locked-down account**; AppContainer remains the researched, technically stronger
> alternative, deferred pending the maintainer's own viability assessment for a small independent
> project. Decisions are recorded below.

## Problem

The `/oneshot-script` skill's system prompt is tuned against Claude Haiku 4.5, on a developer Mac.
The IL5 deployment talks to whatever model the STARK gateway serves, and that model has different
failure modes. Measured on the development model, a ramp of six spec-driven script-generation tasks
scored: four features ~83% per run, one ~25%, one 0% across ten attempts. Those numbers are a
property of the *model*, not the prompt, and there is no way to obtain them for STARK — the gateway
is reachable only from inside IL5, and the harness that produces them is dev-only.

Without on-box measurement, prompt changes for IL5 are guesses. Worse, a prompt tuned to one model
can actively harm another: during development, two rules provably *induced* failures (a `HashSet`
mention produced an invented `LinkedHashSet`; a rule opening with the word "Set" produced an
invented `Set-ErrorActionPreference`), and a 212-line prompt scored no better than its 156-line
predecessor across three samples.

## Goals

- Measure a generation prompt's real pass rate against the model STARK actually serves.
- Make prompt changes on IL5 evidence-based: named runs, honest comparison, drift detection.
- Grow without widening the trust surface: new benchmark content is **data**, never code.
- Do all of it without the *default* IL5 posture changing at all.

## Non-goals

- **Not** a general script runner. It executes only scripts it generated itself, from bundled or
  data-only pack specs, in a scratch directory. No parameter accepts a path to caller code.
- **Not** part of `/buildfeature`, `/apply` or `/task`, and not reachable from them. Those remain
  statically validated and never execute generated code.
- **Not** a ConstrainedLanguage measurement profile (Decision 3 below).
- **Not** automated prompt mutation (Deferred).

## Verified before designing (research round, 2026-07-29)

Local facts, checked in-repo:

- Four `Private\` files already embed compiled C# via `Add-Type` (`Initialize-GenAITuiInput`,
  `Get-GenAIBatteryStatus`, `Save-GenAIScreenBitmap`, `Copy-GenAIScreenToClipboard`) — an
  AppContainer launcher follows an established pattern, not a new dependency class.
- `Invoke-GenAIBuildCall` routes per provider (cli vs http) through the registry, so the harness is
  provider-agnostic for free: on a dev box the same ramp runs against ollama/openwebui/claude.
- `Import-GenAISkill.ps1:39` establishes the built-in + `%APPDATA%` content pattern the pack
  system mirrors.

External facts:

- Microsoft's own [LaunchAppContainer reference tool](https://github.com/microsoft/SandboxSecurityTools/tree/main/LaunchAppContainer)
  demonstrates the exact launch pattern (`CreateProcessAsUser` + `STARTUPINFOEX` +
  `SECURITY_CAPABILITIES`), and documents the default posture: *no filesystem access outside the
  granted subtree, no network, no capabilities* — the boundary is the default, not something built
  from rules. An LPAC (less-privileged) variant exists.
- Under a WDAC/App Control policy with script enforcement,
  [PowerShell automatically runs untrusted (e.g. unsigned) scripts in ConstrainedLanguage](https://learn.microsoft.com/en-us/powershell/scripting/learn/application-control?view=powershell-7.3),
  full-language only for policy-trusted scripts.
- A live probe (pwsh 7, session lowered to ConstrainedLanguage) showed CLM blocks 8 of 13
  constructs the current prompt teaches or the passing scripts use — `List[T]`/`HashSet[T]`/
  `Dictionary`+`StringComparer`, `[datetime]::TryParseExact` as written, `[decimal]::TryParse` as
  written, `[Math]::Abs`, `[pscustomobject]@{}`, `[IO.File]::*`, `Add-Type` — while the cmdlet
  pipeline, `[ordered]@{}`, and (in pwsh 7) the `[regex]::Replace` scriptblock evaluator survive.
  Recorded because it makes Decision 3 load-bearing.
- Sampling variance, measured: the same prompt scored 5/5 then 3/5 on consecutive runs; two prompt
  versions six rules apart scored 10/15 and 9/15 — indistinguishable. Several dev-side prompt
  decisions were later found to be noise reported as signal. Sampling is therefore a design
  requirement here, not polish.

## Decisions (locked with the maintainer, 2026-07-29)

1. **A dedicated locked-down local account is the primary containment for V1, spike first.**
   AppContainer was researched and is the technically stronger primitive (findings preserved
   above), but whether ~150 lines of Win32 interop is a sustainable pathway for a small
   independent project is a question the maintainer has taken away to answer; until it lands, the
   account backend ships first. Gate 2's named-backend design is what makes this swap — and a
   future swap back — an implementation detail rather than an architecture change.
   Refuse-don't-degrade stands: no qualifying backend means `/gauntlet` refuses, never "run it as
   the current user."
2. **Growth scope is all four items**: declarative assertion schema, user pack directory,
   generalized prompt targets, and model-drift tracking with run comparison.
3. **FullLanguage is assumed.** The maintainer's position is that generated scripts do not face
   WDAC/CLM on the hosts where they run. This assumption is load-bearing (see the probe above: under
   CLM the current prompt's core idioms die at first use), so it is recorded with its revisit
   trigger: if `/oneshot-script` outputs are ever run on WDAC-enforced hosts, re-open this — the
   cheap check is a two-line `/doctor` readout of `$ExecutionContext.SessionState.LanguageMode`
   and WDAC script-enforcement state on the target host.

## Security model

### The claim being made, stated honestly

This feature executes code that a language model wrote. No amount of static analysis changes that.
The layers below reduce the blast radius; they do not eliminate the category.

**Static analysis is a quality gate, not containment.** The pre-flight refuses scripts naming
`Invoke-Expression`, `Start-Process`, `Remove-Item`, network cmdlets, and COM by name. That stops
accidents, not adversaries: `& (Get-Command ('Inv' + 'oke-Expression'))` walks through it, as does
any reflection. It must never be described to a reviewer as a sandbox.

### Containment layers (Windows)

| Layer | Mechanism | What it enforces |
|---|---|---|
| **L1 — locked-down account** | `pwsh` launched as a dedicated non-admin local account: no group memberships beyond Users, deny-interactive and deny-remote logon rights, no write ACLs anywhere except the per-run scratch grant, plus explicit deny ACEs on the PowerGenAI app-data root and the operator's profile; outbound traffic blocked by a Windows Firewall rule scoped to the account (`New-NetFirewallRule -LocalUser` SDDL) | Writes land only in scratch; reads of operator data are denied, not merely unrequested; no network egress |
| **L2 — child processes: NOT ENFORCED** | Static pre-flight refusal only (`Start-Process`, `&` to a binary, `Invoke-Expression`, network cmdlets, COM — by name, in the AST) | **Nothing at the OS level.** A generated script that reaches a shell by any name the pre-flight does not list will spawn it. See the decision note below |
| **L3 — wall-clock timeout only** | The launcher stops the task and unregisters it at the deadline. **No memory or CPU cap** | Timeout reaping is proven (13s for a 12s cap). A runaway allocator is bounded by time, not by memory |
| **L4 — audit** | Own append-only `Logs\gauntlet-audit.jsonl`, plus the host's mandated PowerShell script-block logging (Event 4104), which transcribes the generated source verbatim under existing policy | Silent use is impossible; the executed source is captured by controls the ISSO already owns |

**Credential handling.** The account's credential is retrieved from the site's key vault at
invocation (Disposition 4), held as a `SecureString` only for the launch, never persisted, and
never written to any log. Nothing in the harness stores or rotates it. If the vault lookup fails,
the backend qualification probe **refuses** — it does not fall back to prompting.

**Decision 4 (maintainer, 2026-07-29): ship V1 with L2/L3 static-only.** The spike established that
a nested job object does not bind under Task Scheduler, and the three alternatives each cost more
than they are worth right now: deny-execute ACLs are a blocklist, `LogonUser(BATCH)` +
`CreateProcessAsUser` reintroduces the interop budget AppContainer was deferred to avoid, and
further investigation may only confirm the limitation.

The consequence has to be stated without softening, because this spec has already said that static
analysis is not containment — and that judgement does not change just because static analysis is
now the only thing standing here:

- **"No external executables" is a prompt rule and a static check, not an enforced boundary.** A
  generated script that spawns a process the pre-flight's name list does not cover will succeed.
- **There is no memory or CPU cap.** A runaway generation is bounded only by the wall-clock
  timeout, which does work.
- What still holds, and is proven by counter-case, is the part that matters most: the sandbox runs
  as a non-administrative account that **cannot write outside its scratch directory, cannot read
  the operator's profile, and has no network egress**. A spawned child inherits that same token,
  so it inherits those same limits — which is why static-only is defensible here even though it
  would not be on its own.

This is a V1 scope decision, not a finding that the risk is absent. The ISSO questions below carry
it explicitly, and L2/L3 remain the first thing to revisit if the AppContainer research lands.

Dev-side (macOS/Linux, where the harness prototype ran as scratch tooling): the backend
abstraction offers an explicit `dev-unsandboxed` backend that requires
`POWERGENAI_GAUNTLET_DEV_UNSANDBOXED=1` and **refuses on Windows**, keeping the IL5 posture
untouched while letting dev iteration continue. A hardened macOS backend (`sandbox-exec` profile)
is Deferred.

### Gates

All three must pass. Gate 2 keeps the explicit-opt-in property — an admin must *name* the
isolation; the tool never picks one silently.

1. **`$POWERGENAI_ENABLE_GAUNTLET`** — unset in the shipped configuration; absent it, `/gauntlet`
   prints what it would need and exits.
2. **`$POWERGENAI_GAUNTLET_BACKEND`** — names the required isolation backend.
   `account:<name>` is the V1 implementation; `dev-unsandboxed` is dev-box-only and refuses on
   Windows; `appcontainer` is reserved and refuses with "not implemented" until the deferred
   research lands. Unset, or set to a backend that fails its qualification probe on this host
   (account missing, firewall rule absent, deny ACEs absent), means **refuse** — never fall back
   to the current user. The chosen backend is written into every audit record.
3. **Per-invocation typed confirmation** — the operator types `gauntlet` (not `y`) on a screen that
   doubles as the cost preview: model, provider, backend, spec count × samples = gateway calls,
   estimated wall-clock.

### What executes, precisely

Only a file the harness itself wrote, whose content came from a single gateway completion, from a
prompt composed of a bundled or pack-supplied spec sheet plus the configured prompt source. Packs
are data (below), so no code path exists by which caller-supplied *code* reaches the executor.

### Threat model

| Threat | Control |
|---|---|
| Generated script modifies real files | L1 scratch-only writes; static destructive-cmdlet refusal as a non-authoritative second layer |
| Generated script exfiltrates data | L1 no-network default; script only ever sees synthetic fixture data, never user or session data |
| Generated script spawns tools / persists | L2 child-process block |
| Runaway execution | L3 caps + timeout tree-kill |
| Hostile steering of generation | Prompt and specs come from shipped files or data-only packs; steering generation toward chosen code requires editing shipped files — already a privileged act |
| Accidental enablement | Three independent gates, all off by default |
| Silent use | L4 dual audit |

## Architecture

### Packs: benchmark content as pure data

A pack is a folder — built-ins under `Gauntlet\packs\<name>\`, user packs under
`%APPDATA%\PowerGenAI\Gauntlet\<name>\` (mirroring Skills):

- `pack.psd1` — name, description, spec list.
- `specs\NN-<id>.md` — the spec sheet sent verbatim as the user turn.
- `cases\NN-<id>.psd1` — **data only**: a fixture manifest (relative path → file content; named
  parameters, with `{fx}` placeholders resolving to the fixture directory) and a list of
  assertions.

The assertion schema is the growth keystone: because a pack can express checks only in these
types, a user pack can never smuggle executable code. Types (validated against every check the
dev harness actually needed):

| Assertion | Meaning |
|---|---|
| `exitCode` | process exit code equals N |
| `stdoutMatch` / `stdoutNotMatch` | regex against stdout (multiline) |
| `stderrMatch` / `infoMatch` | regex against stderr / the Information stream |
| `orderBefore` | regex A matches at a lower index than regex B (stream or file) |
| `fileExists` / `fileAbsent` | path relative to the fixture |
| `fileMatch` | regex against a produced file's content |
| `csvColumns` | exact ordered header list of a produced CSV |
| `csvCell` | file, row, column, expected value |

`Test-GenAIGauntletPack` lints packs at load and refuses malformed ones; the six dev-side specs
port to this schema as the first built-in pack.

### Prompt targets

The run config names what is being tuned: `-Skill <name>` (any Prompt-type skill's composed body,
`/oneshot-script` being the first), `-PromptPath <file>` (a candidate revision not yet shipped), or
`-Target buildfeature` (`Get-GenAIFeatureSystemPrompt`'s output). Recorded in the run manifest.

### Runs: named, persisted, resumable, comparable

`<appdata>\Gauntlet\runs\<name>\` holds a manifest (prompt source + SHA-256, provider, the
**gateway-reported** model id, backend, sample count, timestamps) plus per-sample artifacts
(generated script, captured streams, findings). Completed (spec, sample) pairs are skipped on
re-run, so an interrupted run resumes. Retention: last 20 runs, oldest pruned with a notice.

- **Sampling**: default **3 samples per spec**; single-sample requires an explicit `-Samples 1`.
  This encodes the measured variance finding directly into the tool.
- **`/gauntlet compare <a> <b>`**: per-spec pass counts side by side. It refuses to declare a
  winner it cannot support — differences within one sample's flip at the given n are reported as
  "indistinguishable at n=<k>", because that is precisely the mistake the dev exercise kept making.
- **Drift detection**: at run start and in `/gauntlet report`, the current gateway-reported model
  id is compared with the most recent run's; a mismatch prints a warning that prior measurements
  no longer describe the serving model. On IL5 the gateway swaps models without notice — this is
  the moment the harness exists for.

### Command surface

`/gauntlet list` (packs, specs, backend qualification state) · `/gauntlet run [-Pack <p>]
[-Only <n..>] [-Skill <s> | -PromptPath <f> | -Target buildfeature] [-Samples <k>] [-Name <run>]`
· `/gauntlet report [<run>]` (findings-first) · `/gauntlet compare <a> <b>` · `/gauntlet rm <run>`.
Progress streams live through `Write-GenAIOutput` with the standard spinner, like `/task run all`.

### Private helpers

`Get-GenAIGauntletPack` (discover + parse + lint), `New-GenAIGauntletFixture`,
`Test-GenAIGauntletScript` (static pre-flight; reuses `Get-GenAIScriptAnalyzerIssues`, skips
cleanly when PSScriptAnalyzer is absent as on IL5), `Invoke-GenAIGauntletSandbox` (backend
dispatch; the only executor), per-backend launchers, `Test-GenAIGauntletAssertion` (pure:
result + assertion → finding or `$null`), `Measure-GenAIGauntletRun` (orchestration),
`Format-GenAIGauntletReport`, `Compare-GenAIGauntletRun`. Public: `Set-GenAIGauntlet` registering
`/gauntlet`.

## Spike — implementation step 0

Before any other code: prove the locked-down-account launch on a Windows dev box (WIN-CI is the
candidate host; the spike executes only our own canary scripts, never model output, so it needs no
sign-off). Success criteria, each verified by a failing counter-case:

1. Provision the account per L1 (script the provisioning so it is reviewable and repeatable);
   launch `pwsh -NoProfile -NonInteractive -File` as that account. **Use a scheduled task with a
   Password logon type (batch logon), not `Start-Process -Credential`** — the latter performs an
   interactive-type logon that L1's own `SeDenyInteractiveLogonRight` refuses.
2. Canary writes inside the granted scratch directory succeed; writes anywhere else — including
   the PowerGenAI app-data root and the operator's profile — fail.
3. Outbound TCP from the child fails with the account-scoped firewall rule present, and succeeds
   for the operator's own session (proving the rule is scoped, not host-wide).
4. `Start-Process` and `& cmd.exe` from the child fail (`ActiveProcessLimit = 1` active).
5. stdout / stderr / Information stream / exit code captured intact through the boundary.
6. Job-object memory cap kills a deliberate allocator; kill-on-close reaps the tree on timeout.

If a criterion is unachievable, record why in this spec before proceeding — and if the account
route fails outright, the AppContainer research (preserved above) is the documented alternative.

## Spike outcome (2026-07-29)

Run on WIN-CI; full write-up in
`docs/superpowers/spikes/2026-07-29-gauntlet-account-backend-findings.md`, with the provisioning
script and the three probes beside it. **8 of 11 checks passed, including every security-critical
one** — identity, scratch-only writes, operator-profile deny on both read and write, account-scoped
network block (proven by a counter-case showing the operator keeps network), exit-code fidelity,
and timeout reaping.

Three things the spike changed in this spec:

- The launcher is a **scheduled task (batch logon)**, ~1s per launch. `Start-Process -Credential`
  is unusable here: it performs an interactive logon that L1's own deny refuses.
- **L2/L3 are unresolved** and now say so. Nested job limits do not bind under Task Scheduler.
- Stream capture is **PowerShell streams only**: `Write-Output`/`Write-Error`/`Write-Warning`/
  `Write-Information` all survive redirection; raw `[Console]::Error` writes do not. The assertion
  schema must therefore target `Write-Error`, and the static pre-flight should warn on
  `[Console]::Error` in generated code, or a script's diagnostics would silently vanish.

## Testing

- Each gate refuses independently — flag unset, backend unset, backend unqualified, confirmation
  not typed — with a mocked sandbox asserting **zero** invocations.
- The backend gate is proven never to fall back to the current user.
- Pack lint rejects each malformed shape (missing spec, unknown assertion type, absolute fixture
  path, oversized content).
- The assertion engine is validated bidirectionally as pure functions: a golden result per case
  and one mutant per assertion, mechanically generated from the schema. The dev harness ran 34
  hand-built mutants and caught a checker bug on the first pass; the schema makes that discipline
  cheap enough to be mandatory.
- Static pre-flight canaries prove refusal fires before execution.
- Sandbox execution tests are the documented exception to "never hit the real host" (alongside
  `Invoke-GenAIVerifyCommand`'s), run a hermetic `exit 0` child, and are skipped off-Windows.
- Report and compare formatters are pure-tested, including the "indistinguishable at n" path.

## Deploy boundary

Adds `Gauntlet\` (packs are data) to the IL5 subset alongside `Skills\` and `Roles\`. With both
environment gates unset — the shipped state — no new code executes and `/gauntlet` is inert.
README gains the command and the two env vars in the same change as implementation, per repo rule.

## Disposition (2026-07-29)

All four questions answered by the maintainer. Recorded verbatim in effect, with the design
consequences that follow.

**1. Acceptable? — Yes, as a PROTOTYPE.** The environment is an isolated network with no internet
connectivity, reaching models that are likewise not internet-connected.

This materially changes one branch of the threat model and leaves the rest intact, so both halves
are stated:

- **Exfiltration to the internet is structurally absent**, not merely blocked. No control in this
  design is what prevents it; the network is.
- **Lateral movement inside the enclave is not.** The account-scoped outbound firewall rule blocks
  *all* egress, LAN included, so it continues to do real work — against reachable internal hosts
  rather than against the internet. It stays.
- **The filesystem controls are unaffected by the air gap.** Scratch-only writes and the deny ACEs
  on the operator profile and app-data root are what stop a generated script touching your
  sessions, memory store, or credentials. Those remain the load-bearing layer.

*Prototype* is recorded as a status, not a formality: this spec must not later be cited as
production approval. **Revisit trigger — if this moves to a production host, or to any network with
egress, re-open question 1, question 4, and Decision 4 (L2/L3), in that order.**

**2. Control assessment? — Covered by the existing `/task verify` execution finding.** The
maintainer's call. The human-authored/model-authored distinction was put to them explicitly and
judged not to require a separate assessment at prototype scope. Noted here so the reasoning is
visible rather than assumed, and so the revisit trigger above reaches it.

**3. Audit retention? — None required.** PowerShell script-block logging is enforced by GPO, which
already captures the executed source. `gauntlet-audit.jsonl` is therefore a **convenience for the
operator, not a compliance artifact**: it stays because `/gauntlet report` and `/gauntlet compare`
read from it, but it carries no retention policy, needs no rotation design, and must not be
described to anyone as the record of what ran. The GPO log is that record.

**4. Password lifecycle? — Managed by a key vault system.** The harness therefore never stores,
caches, or rotates the credential. `Provision-GauntletAccount.ps1` already takes a `SecureString`
and keeps it only for the call; the launcher holds the plaintext only for the duration of
`Register-ScheduledTask` and clears it in a `finally`. The one implementation requirement this adds:
**the backend qualification probe must fail closed when the vault lookup fails** — a missing
credential is a refusal, never a prompt fallback that would leave a human typing a password into a
terminal the design says never handles one.

## Deferred

- **AppContainer backend** — researched and technically the stronger boundary (findings in
  *Verified before designing*); deferred pending the maintainer's own assessment of whether the
  Win32 interop is sustainable for a small independent project. The `appcontainer` backend name is
  reserved, and Gate 2's design accepts it later without architectural change.
- **ConstrainedLanguage measurement profile** — excluded by Decision 3; the revisit trigger and
  the `/doctor` probe are recorded there.
- **Automated prompt mutation** — measuring a prompt is not writing one, and the dev exercise
  showed rule-accumulation inverting past ~150 lines; an auto-rule-adder would likely degrade the
  prompt while reporting success.
- **Best-of-N generation with the checker as judge** — the plausible way past the observed model
  ceiling, but a product behaviour change, not a measurement tool.
- **Hardened macOS dev backend** (`sandbox-exec` profile; the tool is deprecated upstream and
  needs a viability check).
