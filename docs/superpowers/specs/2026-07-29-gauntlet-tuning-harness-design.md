# Prompt-tuning gauntlet (`/gauntlet`) — Design

> **Status: DRAFT — requires ISSO review before any IL5 deployment.** This is the first component
> of PowerGenAI that would **execute code written by the model**. Every other executing capability
> (`/run`, `!`, `/task verify`) runs human-authored input only. That distinction is the whole
> subject of this document; read [Security model](#security-model) before anything else.

## Problem

The `/oneshot-script` skill's system prompt is tuned against Claude Haiku 4.5, on a developer Mac.
The IL5 deployment talks to whatever model the STARK gateway serves, and that model has different
failure modes. Measured on the development model, a ramp of six spec-driven script-generation tasks
scored: four features ~83% per run, one ~25%, one 0% across ten attempts. Those numbers are a
property of the *model*, not of the prompt, and there is currently no way to obtain them for STARK
— the gateway is reachable only from inside IL5, and the harness that produces them is dev-only.

Without on-box measurement, prompt changes for IL5 are guesses. Worse, a prompt tuned to one model
can actively harm another: during development, two rules provably *induced* failures (a `HashSet`
mention produced an invented `LinkedHashSet`; a rule opening with the word "Set" produced an
invented `Set-ErrorActionPreference`), and a 212-line prompt scored no better than its 156-line
predecessor across three samples.

## Goals

- Measure a generation prompt's real pass rate against the model STARK actually serves.
- Make prompt changes on IL5 evidence-based rather than speculative.
- Do so without weakening any existing governance guarantee, and without the *default* IL5
  posture changing at all.

## Non-goals

- **Not** a general script runner. It executes only scripts it generated itself, from bundled
  specs, in a scratch directory.
- **Not** part of `/buildfeature`, `/apply` or `/task`. Those remain statically validated and
  never execute generated code. This capability must not be reachable from them.
- Not a way to run user-supplied scripts. There is no parameter that accepts a path to code.

## Security model

### The claim being made, stated honestly

This feature executes code that a language model wrote, on an IL5 host. No amount of static
analysis changes that. The design below reduces the blast radius; it does not eliminate the
category.

**An AST blocklist is not a security boundary.** The development harness refuses scripts containing
`Invoke-Expression`, `Start-Process`, `Remove-Item` and similar by name. That stops accidents, not
adversaries: `& (Get-Command ('Inv' + 'oke-Expression'))` evades it, as does any reflection through
`[type]::GetMethod`. Static checks are presented here as a *quality* gate that keeps obviously
wrong scripts from running, and must not be described to reviewers as containment.

**The containment must be OS-level.** The recommendation is that the child process run as a
dedicated low-privilege local account that:

- has no network access (host firewall rule denying outbound for that SID);
- has write access only to a per-run scratch directory, and no read access to the user's profile,
  the PowerGenAI app-data root, or the session working directory;
- is not a member of any group granting administrative or share access.

Absent that account, the honest position is that this feature should not be enabled on IL5. A
`ConstrainedLanguage` runspace was considered and rejected as the primary control: it blocks the
.NET calls (`[datetime]::TryParseExact`, `[regex]::Replace`) that legitimate generated scripts
need, so it would make the measurement worthless while still not sandboxing the filesystem.

### Threat model

| Threat | Control |
|---|---|
| Generated script deletes or modifies real files | Low-privilege account; scratch-directory-only write access; static destructive-cmdlet refusal as a second, non-authoritative layer |
| Generated script exfiltrates data | No network for the run account; static network-cmdlet refusal; the script is only ever given synthetic fixture data, never user or session data |
| Generated script runs indefinitely | Hard wall-clock timeout, process tree killed on expiry |
| Model is prompted into writing something hostile | The prompt and the spec sheets are **bundled, not user-supplied**; a user cannot steer generation toward chosen code without editing shipped files, which is already a privileged act |
| Feature enabled accidentally | Three independent gates, all off by default (below) |
| Silent use | Append-only audit log of every run, every generation, every execution |

### Gates

All three must be satisfied. This mirrors `/task verify` (`Invoke-GenAIVerifyCommand.ps1`) but adds
a gate, because that precedent covers **human-authored** commands and explicitly says so.

1. **`$POWERGENAI_ENABLE_GAUNTLET`** — process-level environment flag, unset in the shipped
   configuration. Ships to IL5 unset; absent it, `/gauntlet` prints what it would need and exits.
2. **`$POWERGENAI_GAUNTLET_RUN_AS`** — the name of the low-privilege account to execute as. If
   unset, the command **refuses**, rather than falling back to running as the current user. A
   missing sandbox account must never degrade into "run it as me."
3. **Per-invocation typed confirmation** — the operator types `gauntlet` (not `y`), after a screen
   naming the model, the spec count, and the fact that model-authored code will execute.

### What executes, precisely

Only a file the harness itself wrote, whose content came from a single gateway completion, from a
prompt composed of a bundled `SKILL.md` body plus a bundled spec sheet. There is no code path by
which caller-supplied text reaches the executor.

## Architecture

Bundled data, shipped under a new top-level `Gauntlet\` directory (parallel to `Skills\`):

- `Gauntlet\specs\NN-<id>.md` — spec sheets handed to the model verbatim as the user turn.
- `Gauntlet\cases\NN-<id>.ps1` — per-spec fixture builders and checkers, as data-returning
  scriptblocks. Pure; no execution.

Private helpers:

- `New-GenAIGauntletFixture` — materialises one case's fixture into a fresh scratch directory.
- `Test-GenAIGauntletScript` — the static pre-flight: parse, command and parameter resolution,
  PSScriptAnalyzer Errors, destructive/network/COM refusal. Returns a refusal reason or `$null`.
  Reuses `Get-GenAIScriptAnalyzerIssues`; skips cleanly when PSScriptAnalyzer is absent, as it is
  on IL5.
- `Invoke-GenAIGauntletSandbox` — the executor. Writes the script outside the fixture directory,
  starts a child `pwsh -NoProfile -NonInteractive -File` **as the configured run-as account**,
  captures stdout / stderr / information separately, returns the process exit code, kills the tree
  on timeout. This is the only new code that executes anything.
- `Measure-GenAIGauntletRun` — orchestrates generate → pre-flight → execute → check → audit for
  one case; pure aside from the two calls above.
- `Format-GenAIGauntletReport` — per-feature pass/fail and aggregate rate. Pure.

Public:

- `Set-GenAIGauntlet` registering `/gauntlet [list|run [<n>] [-Samples <k>]|report]`.

Streams and exit codes are captured separately because that is where most defects show: in
development, four of ten failures on the hardest spec produced *no error at all* — a hang or a
silently truncated run with exit code 0.

### Audit

Append-only `Logs\gauntlet-audit.jsonl`, one record per case per sample: timestamp, model, prompt
file hash, spec id, disposition (`refused-static`, `timeout`, `pass`, `fail`), exit code, and the
checker's findings. Never the generated source, and never fixture contents. Written through the
same never-throws discipline as `Add-GenAIMemoryAuditRecord`.

## Sampling, not single runs

`/gauntlet run` defaults to **three samples per spec** and reports an aggregate rate.

This is not a nicety. During development, single-sample comparisons drove several prompt decisions
that later proved to be noise: the same prompt scored 5/5 and then 3/5 on consecutive runs, and two
prompt versions separated by six rules scored 10/15 and 9/15 — indistinguishable. A harness that
reports one run invites exactly the mistake it exists to prevent. Single-sample mode requires an
explicit `-Samples 1`.

## Deploy boundary

Adds `Gauntlet\` to the IL5 subset alongside `Skills\` and `Roles\`. The cases are data, not tests;
`tests\` remains dev-only.

**The default posture on IL5 does not change.** With `$POWERGENAI_ENABLE_GAUNTLET` unset — the
shipped state — no new code executes, and `/gauntlet` is inert.

## Testing

- Every gate refuses independently: flag unset, run-as unset, confirmation not typed. Three tests,
  each asserting the sandbox was never invoked (mock `Invoke-GenAIGauntletSandbox`, assert zero
  calls).
- The run-as gate must be proven to refuse rather than fall back — a test that asserts the sandbox
  is not called with the current user's context.
- Static pre-flight refuses each forbidden category, and a canary case proves the refusal fires
  before execution, not after.
- Checkers are validated bidirectionally as pure functions: each accepts a hand-built golden result
  and rejects one mutant per assertion. The development harness ran 34 such mutants at the outset
  and caught a checker bug on the first pass; that discipline is a requirement here, not an option.
- The sandbox's own execution tests are the documented exception to "never hit the real host",
  alongside `Invoke-GenAIVerifyCommand`'s, and run a hermetic `exit 0` child.

## Open questions for the ISSO

1. Is a dedicated low-privilege local account with no outbound network acceptable, and who creates
   it? Without it, the recommendation is not to enable this.
2. Does executing model-authored code require a separate control assessment, or is it covered by
   the existing `/task verify` execution finding?
3. Retention and review expectations for `gauntlet-audit.jsonl`.
4. Is enabling this on a production IL5 host acceptable at all, or should it be confined to a
   staging host that reaches the same gateway?

## Deferred

- Automated prompt mutation. This measures a prompt; it does not write one. Given that adding rules
  stopped paying off measurably during development, an automatic rule-adder would likely make the
  prompt worse while reporting success.
- Best-of-N generation using the checker as judge. That is a plausible way past the observed
  ceiling, but it is a product behaviour change, not a measurement tool.
