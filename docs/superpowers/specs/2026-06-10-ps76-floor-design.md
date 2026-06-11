# PowerShell 7.6 Floor — Migration Design

**Date:** 2026-06-10
**Status:** Approved
**Goal:** Raise the module's runtime floor from Windows PowerShell 5.1 to PowerShell 7.6 (LTS,
.NET 10): fail fast on 5.1, fix the 7.x error-classification bug, remove 5.1-isms that are now
wrong, retire the encoding guard, and prove the whole suite green under pwsh. This is the enabler
for the follow-on terminal visual-polish project.

## Context

- The user confirmed PowerShell 7.6 + Windows Terminal are available everywhere that matters
  (dev machines and the IL5 deployment target), and chose to raise the floor rather than
  dual-target.
- **Live bug:** `Get-GenAIGatewayErrorHint -ErrorRecord` only understands
  `[System.Net.WebException]`. PowerShell 7.x's `Invoke-RestMethod` throws
  `Microsoft.PowerShell.Commands.HttpResponseException` (whose `.Response` is an
  `HttpResponseMessage`), so on the user's actual runtime the 400/403/404/429/502 classification
  shipped with buildfeature v2 silently degrades to "unknown error". The floor raise makes the
  7.x path primary (and keeps the WebException path: the SSE streamer's `HttpWebRequest` still
  throws WebException on 7).
- The PS 5.1 BOM/ANSI mis-parse bug class (the module's most recurring failure mode) does not
  exist on pwsh: BOM-less UTF-8 is the native default. The guard infrastructure retires.
- This dev box does NOT yet have pwsh installed (verified); Step 0 installs it.

## Constraints (unchanged by this migration)

- One gateway path (`Invoke-GenAIRestCall`), raw hashtable bodies, no external AI endpoints.
- No hardcoded model ids.
- IL5 governance: `/buildfeature` confirm gate + append-only audit; `/run` and `!` execute
  human-typed input only; the pipeline never executes generated code.
- Deploy boundary: `PowerGenAI.psd1`, `PowerGenAI.psm1`, `Public\`, `Private\`, `Skills\` only.

## Design

### 1. Dev environment (Step 0)

- Install PowerShell 7.6 on this dev box: `winget install Microsoft.PowerShell` (online dev box,
  outside IL5). Verify with `pwsh -NoProfile -Command '$PSVersionTable.PSVersion'`.
- Bootstrap Pester 5 + PSScriptAnalyzer INTO pwsh's module scope (pwsh and 5.1 have separate
  module paths): run `./build.ps1 -Task Bootstrap` under pwsh.
- `build.ps1` gains a self-re-exec guard as its first executable statement after `param(...)`:
  when `$PSVersionTable.PSVersion.Major -lt 7`, it relaunches itself via
  `pwsh -NoProfile -File $PSCommandPath -Task $Task` and exits with that exit code (with a clear
  error if `pwsh` is not installed). Existing invocations from any shell keep working; everything
  actually executes on 7.6.

### 2. Manifest + identity

- `PowerGenAI.psd1`: `PowerShellVersion = '7.6'` (import on 5.1 fails fast with the standard
  version error) and `CompatiblePSEditions = @('Core')`.
- `ModuleVersion = '2.0.0'` (floor raise is a breaking change).
- `Private/Show-GenAIBanner.ps1`: stop hardcoding `'1.1.0'`; resolve the version from
  `(Get-Module PowerGenAI).Version` with a `'2.0.0'` literal fallback when the module object is
  unavailable. (`Format-GenAIBanner -Version` keeps its parameter; only the caller's source of
  truth changes.)

### 3. Error classification fix (`Private/Get-GenAIGatewayErrorHint.ps1`)

The `-ErrorRecord` parameter set extracts status/headers from EITHER exception shape:

- Obtain `$resp = $ErrorRecord.Exception.Response` whenever the property exists (duck-typed,
  guarded) — this covers both `WebException.Response` (`HttpWebResponse`) and
  `HttpResponseException.Response` (`HttpResponseMessage`).
- Status: `[int]$resp.StatusCode` works for both shapes (enum -> int).
- Retry-After: try the WebHeaderCollection indexer (`$resp.Headers['Retry-After']`); if that
  fails or yields nothing, try `HttpResponseMessage` semantics — `$resp.Headers.RetryAfter.Delta`
  (TimeSpan) and `TryGetValues('Retry-After')` — normalizing to seconds. All access individually
  guarded; any failure degrades to status-only extraction, then to the raw exception message.
- The pure Raw parameter set (already fully tested) is unchanged; delegation flow is unchanged.
- New unit tests: fabricated fakes of both shapes (an object exposing `Response.StatusCode` +
  WebHeaderCollection-style headers; another exposing `HttpResponseMessage`-style
  `Headers.RetryAfter`), asserting correct Status and RetryAfterSeconds extraction.

### 4. Remove the 5.1-isms that are now wrong

- `Private/Invoke-GenAIRestCall.ps1` and `Private/Invoke-GenAIStreamCall.ps1`: delete the
  `[Net.ServicePointManager]::SecurityProtocol = Tls12` lines (deprecated/no-op on 7; system
  defaults are correct). `Expect100Continue` handling, if still present, is reviewed the same way.
  The `HttpWebRequest` SSE implementation itself is KEPT (works on 7; rewrite is out of scope).
- `Public/New-GenAIFeature.ps1` prompt text:
  - contractCore: "Windows PowerShell 5.1 only. No ??, no ?., no ternary." becomes
    "PowerShell 7 (pwsh). Modern syntax (??, ?., ternary) is allowed." The use-real-commands
    bullet's "stock Windows PowerShell 5.1" likewise becomes "PowerShell 7 (pwsh)".
  - The generated-feature CBH template in `Test-GenAIFeatureBody` (`.NOTES Generated by
    /buildfeature on <date>. Windows PowerShell 5.1.`) becomes `... PowerShell 7.6+.`
- `Private/Get-GenAIFeatureCritique.ps1` system prompt: reviewer persona becomes
  "strict PowerShell 7 code reviewer"; "commands that do not exist in Windows PowerShell 5.1"
  becomes "commands that do not exist in PowerShell 7 on Windows"; the "PowerShell 7-only syntax
  (??, ?., ternary)" item is REMOVED from its runtime-breaking list (that syntax is now legal);
  the remaining items stand.
- `Private/Test-GenAIFeatureBody.ps1` unknown-command issue message: "not available in Windows
  PowerShell 5.1 on this system" becomes "not available in PowerShell 7 on this system" (its
  test matches on the command name, not this phrasing, so the test is unaffected).
- `Private/Test-GenAIFeatureBody.ps1` text-level scans:
  - REMOVE the PS7-operator warning scan (legal syntax now).
  - REMOVE the non-ASCII body warning (BOM-less UTF-8 is native; Windows Terminal renders it).
  - KEEP the Prompt-double-call warning (still valid).
  - The `$scrubbed` string-stripping machinery goes away with the scans it served.
- Tests for the removed warnings are deleted (`warns on PS7-only operators`, `does not fire the
  PS7 warning for ?? inside a string`, `does not fire the PS7 warning for ?? inside a
  here-string`, `warns on non-ASCII characters in the body`); the Prompt-double-call test stays.

### 5. Encoding regime + documentation

- DELETE `tests/Encoding.Tests.ps1` (the BOM guard). Existing BOMs in source files stay
  (harmless); no mass re-encoding.
- `CLAUDE.md` rewrite:
  - Golden rule 1 becomes: "**PowerShell 7.6+ (pwsh) only.** The manifest enforces it; module
    import on Windows PowerShell 5.1 fails fast. Modern syntax (`??`, `?.`, ternary) is welcome."
  - Golden rule 6 (encoding) becomes: "**File encoding:** UTF-8; BOM optional (pwsh reads
    BOM-less UTF-8 natively). Existing BOMs are harmless - do not churn them."
  - Develop section: commands run under pwsh (`build.ps1` self-re-execs; note the Bootstrap-under-
    pwsh requirement). Test-conventions section: drop the BOM-guard reference.
  - Architecture bullets: remove "Windows PowerShell 5.1" phrasing where it appears.
- `.forgejo/` workflow: the (dormant) job invokes `pwsh` instead of `powershell`.
- Mechanical `.NOTES` sweep across `Private/*.ps1` and `Public/*.ps1`: the literal
  "Windows PowerShell 5.1." becomes "PowerShell 7.6+." (string replace; CBH only — no code
  changes ride along). Test files' incidental comments may be updated where touched, not swept.

### 6. Suite shakeout under pwsh

- Run `./build.ps1 -Task Test` (now executing under pwsh) and fix version drift until green.
  Expected drift candidates: `ConvertFrom-Json` array enumeration differences,
  `Set-Content -Encoding UTF8` now writing BOM-less (any test asserting BOM bytes),
  `$Host.UI.RawUI` behavior in headless pwsh, culture/format differences. Unknowns are expected;
  this task is the point of the migration.
- Lint under pwsh PSScriptAnalyzer: 0 errors.
- A new trivial manifest test asserts `PowerShellVersion` is `7.6` and `ModuleVersion` is
  `2.0.0` (locks the floor against accidental regression).

## Components

| File | Change |
|---|---|
| `build.ps1` | self-re-exec via pwsh; Bootstrap installs into pwsh scope |
| `PowerGenAI.psd1` | PowerShellVersion 7.6, CompatiblePSEditions Core, ModuleVersion 2.0.0 |
| `Private/Get-GenAIGatewayErrorHint.ps1` | dual exception-shape extraction (the live bug fix) |
| `Private/Invoke-GenAIRestCall.ps1`, `Private/Invoke-GenAIStreamCall.ps1` | drop TLS pin |
| `Private/Test-GenAIFeatureBody.ps1` | remove PS7-syntax + non-ASCII scans; CBH template 7.6+ |
| `Public/New-GenAIFeature.ps1` | contract text: PS 7, modern syntax allowed |
| `Private/Get-GenAIFeatureCritique.ps1` | reviewer prompt: PS 7; drop PS7-syntax item |
| `Private/Show-GenAIBanner.ps1` | version from module object (2.0.0 fallback) |
| `tests/Encoding.Tests.ps1` | DELETE |
| `tests/*` | drift fixes; removed-warning tests deleted; manifest-floor test added |
| `CLAUDE.md`, `.forgejo/*` | rules 1+6 rewrite, pwsh everywhere |
| `Private/*.ps1`, `Public/*.ps1` | mechanical .NOTES sweep 5.1 -> 7.6+ |

## Testing strategy

All gateway calls stay mocked; no test executes generated code (IL5 invariant). The acceptance
bar is the EXISTING suite (minus retired tests, plus the new error-shape + manifest tests) fully
green under pwsh 7.6, with lint 0 errors under pwsh. Error-hint fakes cover both exception
shapes without any network use.

## Out of scope (deliberate)

- HttpClient/SSE streaming rewrite; `Invoke-RestMethod` retry/`-StatusCodeVariable` adoption.
- `ForEach-Object -Parallel` triage speedups.
- `$PSStyle` adoption and ALL visual features (next project).
- Syntax-modernizing existing working code (`??`/ternary rewrites of current files).
- README/user-facing docs beyond CLAUDE.md.

## Acceptance criteria

1. `Import-Module PowerGenAI` under pwsh 7.6 succeeds; the full suite passes under pwsh
   (`./build.ps1 -Task Test` from any shell); lint 0 errors under pwsh.
2. Import under Windows PowerShell 5.1 fails fast with the manifest's version error (manually
   verified once on this box, where both runtimes exist).
3. `Get-GenAIGatewayErrorHint -ErrorRecord` extracts status + Retry-After from BOTH
   WebException-shaped and HttpResponseException-shaped errors (unit-tested fakes).
4. `/buildfeature` prompts, critique prompt, and validator no longer reference 5.1 or flag PS7
   syntax; generated-feature CBH says PowerShell 7.6+.
5. `tests/Encoding.Tests.ps1` is gone; CLAUDE.md rules 1 and 6 match section 5 of this spec;
   the Forgejo workflow uses pwsh.
6. Manifest floor locked by test (PowerShellVersion 7.6, ModuleVersion 2.0.0).
