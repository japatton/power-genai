# Git-Engine Performance — Design

**Date:** 2026-06-22
**Status:** Approved (brainstorm). Next: implementation plan (writing-plans).
**Source:** PR #1 of the performance audit (`docs/perf-review-2026-06-22.md`), themes #1 (git object-store byte cache) and #2 (.gitignore rule reload + regex recompile), plus the co-located low-severity micro-opts in the same engine files.

## Problem

The pure-PowerShell git engine re-reads whole `.pack`/`.idx` files from disk on every object lookup
and reloads + recompiles all `.gitignore` rules on every path during a status walk. Because callers
fan out (one object lookup per commit in a log DAG walk, per blob in a tree/diff, per file in a
status walk), a single `/git log|diff|status|checkout`, `/checkpoint`, `/apply`, or the 30s TUI
git probes turns into O(objects x packsize) redundant disk IO and O(files) full recursive
`.gitignore` rescans. None of it is algorithmically necessary: pack/idx bytes are immutable for a
given mtime, and the rule set is constant across a single walk.

## Goals

- Eliminate the redundant whole-file pack/idx reads with a shared, mtime-keyed byte cache.
- Eliminate the per-path `.gitignore` reload by loading rules once per walk and threading them down;
  precompile rule patterns to `[regex]` so they are not recompiled per path x rule.
- Fold in the cheap, byte-identical micro-opts that live in the same engine functions (directory
  enumeration, a hoisted type-name map, static SHA-1, and hex encoding).
- Preserve behavior exactly; keep the existing git test suites green and add targeted coverage.

## Non-goals

- Memory-mapped packfile seek/decode (the endgame for multi-GB packs) - the byte cache already
  removes the redundant-read cost for typical repos.
- A parse-level cache of decoded git objects or parsed idx tables (more memory, correctness risk;
  the byte cache captures the dominant win).
- The TUI wrap-cache (audit theme #3) and the `New-GenAICheckpoint` double-walk - separate PRs.
- Cross-call rule caching for the TUI probes (the in-walk threading already collapses N+1 -> 1 per
  probe; the probes are 30s-throttled).

## Decisions (resolved in brainstorm)

1. **Byte-cache bound = per-path entry + size cap (Option A).** One cached `byte[]` per pack/idx file
   path (keyed by mtime + length so repacks invalidate); files over a `256MB` cap are read directly
   and not cached. The cap subsumes the "always cache idx" refinement - idx files are KB-low-MB, so a
   size cap never skips them and only ever protects against a giant `.pack`.
2. **Scope = core themes + co-located micro-opts.** Themes #1 and #2 plus the low-severity same-file
   cleanups (hex via `[Convert]::ToHexStringLower`, static SHA-1 `HashData`, hoisted type-name map,
   `EnumerateFiles`).
3. **gitignore regex must use `RegexOptions.IgnoreCase`** to preserve the current `-match`
   (case-insensitive) behavior - the one correctness trap in the naive "store as `[regex]` + `.IsMatch`"
   fix.

## Architecture

One new file plus edits to five engine files. The module loader dot-sources `Private/*.ps1` by glob,
so the new file auto-loads; no manifest change.

### New: `Private/GenAIGitByteCache.ps1`

Module-scoped state defined at file load:

- `$script:genAIGitByteCacheMaxBytes = 256MB` - named constant (env-overridable later if ever needed;
  no env knob now).
- `$script:genAIGitByteCache = @{}` - hashtable keyed by full file path -> `@{ Mtime; Length; Bytes }`.

Functions:

- `Get-GenAIGitFileBytesCached -Path <string>` -> `byte[]`:
  1. Read `LastWriteTimeUtc.Ticks` and `Length` from `[System.IO.FileInfo]::new($Path)`.
  2. If `$script:genAIGitByteCache[$Path]` exists and its `Mtime` and `Length` both match -> return
     the cached `Bytes`.
  3. Else `$bytes = [System.IO.File]::ReadAllBytes($Path)`. If `Length -le
     $script:genAIGitByteCacheMaxBytes`, store `@{ Mtime; Length; Bytes }` under `$Path`. Return
     `$bytes` either way (over-cap reads are returned uncached - identical to today's behavior).
- `Clear-GenAIGitByteCache` -> `$null`: resets the dict to `@{}` (for tests and a future
  repo-switch hook).

Correctness: pack/idx content is immutable for a given (path, mtime, length); a repack changes
mtime/length -> cache miss -> re-read + replace, so at most one live `byte[]` per path. The engine is
single-threaded (the spinner ThreadJob never touches git), so no locking is required. `$script:` is
module scope -> reset on `/reload` and per process; keyed by full path so different repos/sessions
never serve each other's bytes.

### Edits - Theme #1 (byte cache + same-function micro-opts)

`Private/GenAIGitPackIndex.ps1`:
- `Find-GenAIGitPackOffset` (line 22): `$idx = Get-GenAIGitFileBytesCached -Path $IdxPath`.
- `Resolve-GenAIGitPackId` (lines 65-66): iterate `[System.IO.Directory]::EnumerateFiles($packDir,
  '*.idx')`; read each idx via `Get-GenAIGitFileBytesCached`.
- Hex (line 72): `[Convert]::ToHexStringLower($idx, $namesStart + $m * 20, 20)`.

`Private/GenAIGitPackReader.ps1`:
- Hoist the type-name map to `$script:genAIGitPackTypeNames = @{ 1='commit'; 2='tree'; 3='blob';
  4='tag' }` at file load; `Get-GenAIGitPackObjectAt` references it (was rebuilt per delta-recursion).
- Hex (line 81, ref-delta base id): `[Convert]::ToHexStringLower($Pack, $p, 20)`.
- `Get-GenAIGitPackObject` (lines 102-107): iterate `[System.IO.Directory]::EnumerateFiles($packDir,
  '*.idx')`; on a hit, `$packPath = [IO.Path]::ChangeExtension($idxPath, '.pack')`;
  `$pack = Get-GenAIGitFileBytesCached -Path $packPath`. `$idxPath` is the string path now (no
  `FileInfo`); pass it as `-IdxPath`.

### Edits - Theme #1 hex/SHA-1 in codec + index

`Private/GenAIGitCodec.ps1`:
- `Get-GenAIGitObjectId` (lines 17-18): replace `[SHA1]::Create()` + `ComputeHash` + `Dispose` (and
  the try/finally) with `$hash = [System.Security.Cryptography.SHA1]::HashData($framed)`.
- Hex (line 19, object id): `[Convert]::ToHexStringLower($hash)`.
- Hex (line 53, tree entry id): `[Convert]::ToHexStringLower($Content, $shaStart, 20)`.

`Private/GenAIGitIndex.ps1`:
- Hex (line 20, index entry id): `[Convert]::ToHexStringLower($b, $p + 40, 20)`.
- Any SHA-1 site in this file is converted to `HashData` **only if** it is a one-shot `ComputeHash`
  over a complete buffer; if it is incremental (`TransformBlock`/`TransformFinalBlock`), leave it.

Hex overload note: the implementer verifies that the lowercase 3-arg overload
`[Convert]::ToHexStringLower(byte[], int, int)` exists on the runtime (PowerShell 7.6 / .NET 9). If
absent, fall back to `[Convert]::ToHexString(<args>).ToLowerInvariant()` - byte-identical lowercase
hex, still dropping the regex `-replace`.

### Edits - Theme #2 (.gitignore)

`Private/GenAIGitIgnore.ps1`:
- `Get-GenAIGitIgnoreRule` (line 56): store
  `Regex = [regex]::new((Convert-GenAIGitIgnoreGlob -Glob $line -Anchored:$anchored),
  [System.Text.RegularExpressions.RegexOptions]::IgnoreCase)` - a compiled `[regex]` instance, not a
  pattern string. `IgnoreCase` is **required** to preserve the current case-insensitive `-match`
  behavior. No `Compiled`, no `CultureInvariant`.
- `Get-GenAIGitIgnoreMatch` (lines 90, 94): replace `$candidate -match $r.Regex` and `$sub -match
  $r.Regex` with `$r.Regex.IsMatch($candidate)` / `$r.Regex.IsMatch($sub)` (boolean only; `$matches`
  was never read here).
- `Test-GenAIGitIgnored` (lines 99-104): add an optional `[AllowEmptyCollection()][object[]]$Rules`
  parameter. Inside: `$rules = if ($PSBoundParameters.ContainsKey('Rules')) { $Rules } else {
  Get-GenAIGitIgnoreRule -RepoPath $RepoPath }`. Standalone callers/tests keep working via the load
  fallback.

`Private/GenAIGitStatus.ps1`:
- `Get-GenAIGitWorkingFile` (line 8): capture `$rules = Get-GenAIGitIgnoreRule -RepoPath $RepoPath`
  once; derive `$hasRules = $rules.Count -gt 0`; thread `-Rules $rules` into both
  `Test-GenAIGitIgnored` calls (lines 18, 20). Collapses N+1 full recursive scans per walk to 1, and
  transitively speeds every path that calls through `Get-GenAIGitWorkingFile`/`Get-GenAIGitStatus`
  (status, `/git add .`, snapshot/checkpoint walks, `/apply`, skill context, the two 30s TUI probes).

## Data flow

`/git log` (packed repo): walk the commit DAG -> per commit `Get-GenAIGitObject` -> pack lookup. The
first lookup reads `.idx`+`.pack` once into the cache; every subsequent lookup in the same command
(and later commands) hits the cache. O(objects x packsize) disk IO -> one read per file.

`/git status`: `Get-GenAIGitWorkingFile` loads the rule set once (compiled regex), walks the tree
passing `-Rules` to each `Test-GenAIGitIgnored`. O(files) full recursive `.gitignore` rescans -> 1.

## Error handling

- `Get-GenAIGitFileBytesCached` does no error swallowing - `[IO.File]::ReadAllBytes` /
  `[IO.FileInfo]` exceptions propagate exactly as the direct calls do today (callers already guard
  pack-dir existence with `Test-Path`).
- Over-cap files are read directly and returned uncached - identical to current behavior, never an
  error.
- gitignore: an empty rule set still works (`[AllowEmptyCollection()]`; `Get-GenAIGitIgnoreMatch`
  already accepts an empty `-Rules`). `Get-GenAIGitWorkingFile` keeps its existing `-not $hasRules`
  short-circuit so a repo with no rules never invokes the matcher.

## Performance

Pack/idx reads collapse from O(objects) per command to one read per file per (mtime); the dominant
`/git log|diff|checkout` cost on packed repos drops by orders of magnitude. The `.gitignore` walk
drops from O(files) recursive rescans + O(files x rules) regex recompiles to one scan + one compile
per rule per walk. Micro-opts (static SHA-1, `ToHexStringLower`, hoisted type map, `EnumerateFiles`)
are individually small but free and on real paths. Memory is bounded to roughly the repo's live pack
footprint, with the 256MB-per-file cap as a guardrail against a giant pack.

## Governance / deploy (IL5)

All changes are `Private/` (engine) plus one optional parameter on a private function - pure
PowerShell, no new binaries, ships to IL5. No model calls, no execution of anything. The byte cache
holds only immutable on-disk object bytes the engine already read.

## Testing

- **New `tests/Private.GitByteCache.Tests.ps1`** (TestDrive, no real repo): returns the file's bytes;
  a second read of an unchanged file returns identical content; changing the file's content/mtime
  invalidates and returns the new bytes; a file larger than a (test-lowered) cap is returned but not
  stored; `Clear-GenAIGitByteCache` empties the cache.
- **New gitignore case-insensitivity regression** (in `Private.GitIgnore.Tests.ps1` or a sibling): a
  rule `FOO` ignores `foo`, locking the `RegexOptions.IgnoreCase` requirement.
- **Keep green:** `Private.GitIgnore.Tests.ps1` (check-ignore parity matrix), `Private.GitLog.Tests.ps1`,
  `Private.GitPackIntegration.Tests.ps1` (real-git cross-validation / self-hash oracle),
  `Private.WorkspaceSnapshot.Tests.ps1`, plus the full Pester suite and `./build.ps1 -Task Lint`
  (0 Error-severity).
- Tests must not hit the network or a real user repo; use TestDrive and the existing git test
  fixtures. The pack-integration tests are skip-if-no-git as today.

## Out of scope / future

Memory-mapped packfile decode; parsed-idx/decoded-object caching; the `New-GenAICheckpoint`
double-walk; the TUI wrap-cache; an env-configurable cache cap.
