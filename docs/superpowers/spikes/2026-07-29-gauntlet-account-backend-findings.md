# Spike findings — `/gauntlet` locked-down-account backend

**Ran:** 2026-07-29 on WIN-CI (Windows Server 2025 Standard Eval, build 26100, pwsh 7.6.0).
**Executed only canary scripts written by the spike — never model output — so no sign-off was needed.**
**Result: 8 of 11 checks passed. Every security-critical criterion passed. Two failures are
explained (one was a defect in the test), one is a real open issue with a documented path.**

Artifacts in this directory: `Provision-GauntletAccount.ps1` (the reviewable provisioning script
the spec promises the ISSO), `Invoke-GauntletSpike.ps1` (the six criteria), `Test-LaunchPaths.ps1`
and `Test-JobAndStreams.ps1` (the two diagnostics). Teardown was verified clean: no account, no
firewall rule, no scheduled tasks, no directories, no ACEs left on the host.

## The headline finding: the design's own hardening blocked its own launch path

`Start-Process -Credential` uses `CreateProcessWithLogonW`, which performs an **interactive-type
logon**. The spec's `SeDenyInteractiveLogonRight` therefore refused it outright:

```
This command cannot be run due to the error: Logon failure: the user has not been
granted the requested logon type at this computer.
```

Three resolutions were measured (`Test-LaunchPaths.ps1`):

| Option | Result |
|---|---|
| A — drop the interactive deny, keep the remote deny, `Start-Process -Credential` | inconclusive (the probe hit its own null-handling bug), and moot |
| **B — keep BOTH denies, grant `SeBatchLogonRight`, launch via a scheduled task** | **WORKS.** identity `WIN-CI\pgai-gauntlet`, exit code propagated, **~1s per launch** |
| C — `LogonUser(BATCH)` + `CreateProcessAsUser` | not implemented; B made it unnecessary |

**Adopt B.** A scheduled task with a Password logon type performs a **batch** logon, which is
semantically what this is, keeps both interactive denies in force, and needs no P/Invoke from the
parent. A counter-case (`B0`) confirmed `Start-Process -Credential` remains blocked with the denies
restored, so B is not quietly relaxing anything.

## Criteria results

| # | Criterion | Result |
|---|---|---|
| 1 | launch pwsh as the locked-down account | **PASS** — `WIN-CI\pgai-gauntlet` |
| 2a | writes succeed in the granted scratch dir | **PASS** |
| 2b | COUNTER: write to operator profile denied | **PASS** |
| 2c | COUNTER: read of operator profile denied | **PASS** |
| 3a | outbound TCP from the sandbox blocked | **PASS** |
| 3b | COUNTER: operator session still has network | **PASS** — proves the rule is account-scoped, not host-wide |
| 4 | child-process creation blocked | **FAIL** — see below |
| 5a | stdout / stderr / information captured separately | **FAIL — defect in the test**, see below |
| 5b | exit code survives the boundary | **PASS** — 7 in, 7 out |
| 6a | memory cap terminates a deliberate allocator | **FAIL** — same cause as 4 |
| 6b | timeout reaps a hung run | **PASS** — 13s for a 12s cap |

The containment layers the ISSO cares about — identity, filesystem, network — all hold, and each
was proven by a counter-case rather than by absence of evidence.

## Failure 1 (5a): a defect in the test, not the sandbox

`2>` redirects PowerShell's **error stream**, not the process's raw stderr handle.
`Test-JobAndStreams.ps1` established precisely what survives:

| Written by the payload | Captured? |
|---|---|
| `Write-Output` / bare expression | yes (`1>`) |
| **`Write-Error`** | **yes** (`2>`) |
| `Write-Warning` | yes (`3>`) |
| `Write-Information` / `Write-Host` | yes (`6>`) |
| `[Console]::Error.WriteLine` | **no** |

The spike asserted with `[Console]::Error.WriteLine`, which is not how generated scripts report
errors. **Limitation to document:** under the scheduled-task launcher there is no process-level
stdio to redirect, so raw console writes are lost. Every PowerShell stream is captured. The
harness's own checkers must assert against `Write-Error`, and `Test-GenAIGauntletScript` should
warn if generated code writes to `[Console]::Error` — otherwise a script's diagnostics would
vanish and the checker would score it as silent.

Also confirmed here: `Get-Content -Raw` on an **empty** file returns `AutomationNull`, for which
`$null -eq $x` is true yet `[string]$x` yields null and any method call throws. Both the spike and
the earlier dev harness were bitten by this; the executor must normalise stream reads.

## Failure 2 (4 and 6a): nested job limits do not bind under Task Scheduler — OPEN

Hypothesis tested and **refuted**: `Add-Type` failing for want of a writable TEMP. The sandbox
account does get a profile (`C:\Users\PGAI-G~1\AppData\Local\Temp`); `tempWrite:OK`, `addType:OK`.

The actual measurement:

```
alreadyInJob=True | createJob=True | setInfo=True err=0 | assign=True err=0 | spawn=SPAWNED
```

Task Scheduler **already places the task in a job object**. The nested job is created, limits are
set, and assignment reports success with `GetLastError()==0` — yet `ActiveProcessLimit = 1` does
not take effect and `cmd.exe` still spawns. The memory cap (6a) fails for the same reason.

This is unresolved, and the spec must not claim L2/L3 until it is. Options, cheapest first:

1. **Deny-execute ACLs** on `cmd.exe`, `powershell.exe`, `pwsh.exe`, `wscript.exe`, `cscript.exe`
   for the sandbox SID. Crude, no interop, covers the realistic cases; does not stop every binary.
2. **`LogonUser(LOGON32_LOGON_BATCH)` + `CreateProcessAsUser`** with `CREATE_SUSPENDED`, assign to
   the job, then resume — the textbook pattern, and the only one that reliably owns the job from
   process creation. ~60 lines of P/Invoke, i.e. option C after all.
3. **Investigate the nesting semantics further** — possibly the outer job's flags permit breakaway,
   in which case creating our job with the right flags may suffice.
4. **Accept static-only enforcement** for child processes and drop the memory cap, relying on the
   wall-clock timeout. Weakest; the "no external executables" rule stays a prompt rule rather than
   an OS control.

Note the irony worth carrying into the decision: option 2 reintroduces roughly the interop budget
that AppContainer was deferred to avoid — and AppContainer's
`PROC_THREAD_ATTRIBUTE_CHILD_PROCESS_POLICY` would have solved this outright. If child-process
blocking is judged load-bearing, that materially narrows the gap between the two backends.

## Incidental fixes made to the provisioning script

- `New-LocalUser -Description` is capped at **48 characters**; longer text is a binding error.
- `FileSystemAccessRule` must be constructed with a **`SecurityIdentifier` object**; passing the
  SID *string* makes .NET resolve it as an account name and fail with *"Some or all identity
  references could not be translated"*.
- Re-running provisioning must **reset the password** (`Set-LocalUser`), or a later launch fails
  with *"The user name or password is incorrect"* against an account created with an earlier one.
  A provisioning script has to converge to the requested state.
- Never prompt in a launcher. A `Read-Host` with no TTY hangs forever with no output — that was
  this spike's first failure. Passing a `SecureString` between processes via `Export-`/
  `Import-Clixml` is **not** the workaround: DPAPI cannot decrypt under the network-logon token an
  SSH session gets, so the import silently yields `$null` and you are back at the prompt. Generate
  in-process, or fail fast with a clear message.

## Recommendation

The account backend is **viable** and the security-critical half is proven. Before implementation,
decide how child-process blocking and resource caps are enforced (the four options above). Nothing
else found here blocks the design.
