# PowerGenAI — PowerShell 7.6 Performance & Efficiency Audit

> **Date:** 2026-06-22 · **Scope:** entire module (187 files, ~12K LOC), main branch.
> **Method:** multi-agent audit — 18 subsystem deep-reads + 6 repo-wide anti-pattern sweeps,
> each finding adversarially re-verified by an independent agent, then synthesized.
> **Result:** 93 candidate findings → **56 confirmed** (0 critical, 8 high, 13 medium, 35 low),
> 37 rejected as false-positive / cold-path / negligible.
> Dev-only artifact (not part of the IL5 deploy set).

## 1. Executive Summary

PowerGenAI is in good performance health overall: **no critical issues, and the codebase already uses the right idioms in most places** — pure state machines for the TUI, a row-diff layer that suppresses redundant console writes, `[List[T]]` accumulators in newer code, and 30s throttles on background git probes. Of 93 candidate findings, 56 were confirmed real and 37 rejected as false positives, cold-path noise, or negligible micro-optimizations.

The confirmed issues cluster into **three themes that account for nearly all the genuine impact**, plus a long tail of low-severity polish:

1. **No byte-cache in the pure-PowerShell git object store.** Every packed-object lookup re-reads the *entire* `.pack` and `.idx` from disk via `[IO.File]::ReadAllBytes`, with no cache. Because callers fan out (one lookup per commit in a log walk, per tree/blob in a tree expansion, per staged file in commit-message drafting), a single `/git log`, `/git diff`, `/checkout`, or `/checkpoint` on a *packed* repo turns into O(objects × packsize) disk IO — potentially hundreds of megabytes of redundant reads for one interactive command. This is the single most impactful cluster (8 confirmed findings, 4 of them high severity). It only bites externally-packed repos (the module itself writes loose objects), which is the common steady state after `git gc` or on fresh clones.

2. **`.gitignore` rules are reloaded and recompiled per path during every status walk.** `Test-GenAIGitIgnored` calls `Get-GenAIGitIgnoreRule` on *every* file and directory, and each call does a full recursive `Get-ChildItem -Recurse` over the whole repo plus a regex recompile of every rule. A status over N working files = O(N) full recursive rescans. Patterns are also stored as strings and re-matched via `-match`, recompiling each (path × rule). This is the engine cost behind `/git status`, `/apply`, `/checkpoint save`, and the TUI dirty-dot/header probes (6 confirmed findings, 3 high).

3. **The TUI re-wraps the entire scrollback buffer per frame, and the per-streamed-line render makes it quadratic.** `Get-GenAITuiFrame` unconditionally re-wraps all ≤5000 logical lines into per-row hashtables on every dirty frame, discarding all but the ~30 visible rows. Worse, streaming calls the frame builder once per emitted line, so one AI reply is O(lines²) in buffer size. Drag-select re-wraps twice per mouse-move. No wrap cache exists (4 confirmed findings, 2 high).

Everything else — `+=` array growth, pipeline-in-loop, per-line regex rebuilds, redundant scriptblock allocations — is real but low-severity: correct to fix in a sweep, but individually sub-millisecond and dwarfed by the three themes above or by the network round-trips they sit behind.

---

## 2. Top Quick Wins (ranked by impact × low-risk)

All of these are behavior-preserving. The git byte-cache (#1) is the single highest-leverage change because it subsumes five separate findings.

| # | File:line | Change | Why it pays off |
|---|-----------|--------|-----------------|
| 1 | `Private/GenAIGitPackReader.ps1:106` + `Private/GenAIGitPackIndex.ps1:22` | Add a module-scoped `$script:genAIPackCache`/`$script:genAIIdxCache` keyed by full path + `LastWriteTimeUtc.Ticks` + length; route both `ReadAllBytes` calls through `Get-GenAIGitFileBytesCached`. | Collapses O(objects × packsize) disk IO to one read per file per command. Fixes 5 findings at once (pack read, idx read, staged-diff, checkout, resolve). Pack/idx are immutable for a given mtime → byte-identical output. |
| 2 | `Private/GenAIGitStatus.ps1:8` + `Private/GenAIGitIgnore.ps1:104` | Capture `$rules = Get-GenAIGitIgnoreRule` once in `Get-GenAIGitWorkingFile`, add an optional `[object[]]$Rules` param to `Test-GenAIGitIgnored` (falls back to a load when absent), and thread `-Rules $rules` into both calls. | Eliminates N redundant full recursive `.gitignore` rescans per status pass. Single biggest non-IO win for `/git status`, `/apply`, `/checkpoint`. Rule content identical → verdicts unchanged. |
| 3 | `Private/GenAIGitIgnore.ps1:56,90,94` | Store `Regex = [regex]::new(Convert-GenAIGitIgnoreGlob ...)` instead of a string; call `$r.Regex.IsMatch(...)` in `Get-GenAIGitIgnoreMatch`. | Stops per-(path × rule) regex recompilation. Compounds with #2. Patterns are structural (no culture-sensitive literals) → identical matches. Land #2 first so the regex objects are built once. |
| 4 | `Private/Get-GenAITuiFrame.ps1:64` + `Private/Add-GenAITuiLine.ps1` | Add `$State.LinesVersion` (bump on append and trim) and `$State.VisCache=@{Version;Width;Rows}`; reuse rows when version+width match. For streaming, append-wrap only the new line incrementally and rebase/invalidate on cap-trim. | Per-keystroke wrap → O(viewport); per-response → O(N) instead of O(N²). The hottest path in the TUI. Cache must reproduce `ConvertTo-GenAITuiVisualLine` output exactly (LineIndex/CharStart/Length/Text/Color/Segments). |
| 5 | `Private/Update-GenAITuiState.ps1:34` (drag) | Have the `$getVis` drag closure consult the same `$State.VisCache` from #4 (key on version, **not** `Lines.Count` — count is stable at the 5000 cap while content shifts). | Drag-select and 100ms edge-auto-scroll each do *two* full buffer wraps per event today; cache makes both O(viewport). |
| 6 | `Private/Get-GenAIInlineSegment.ps1:30,33` + `Private/Get-GenAILineColor.ps1:29-31` | Hoist `$script:GenAIInlineRx = [regex]::new('(`[^`]+`)|(\*\*[^*]+\*\*)|([✅✔✖❌⚠]️?)', Compiled)` at file load; in `Get-GenAILineColor` use a literal `-match '\*\*.*?\*\*'` (drop the `$star`/`$slash` interpolation). | Per-rendered-line on every AI turn. Note: do **not** use a cached `[regex].IsMatch` for the bold check — benchmarked *slower* than the native literal `-match`; the inline alternation is the one that benefits from a cached compiled instance. |
| 7 | `Private/ConvertTo-GenAIStreamLine.ps1:33-34,38-79` | Move `$width`/`$ascii` and the three scriptblock literals (`$emitNormal`/`$renderTable`/`$consume`) inside an `if ($buf.Contains([char]10) -or $Flush) {...}` guard. | Runs per SSE chunk (hundreds/reply). The common no-newline chunk currently pays a `$env:POWERGENAI_NOCOLOR` read, `[Console]::IsOutputRedirected`, a `$Host.UI.RawUI` walk, and three closure allocations for nothing. |
| 8 | `Private/Get-GenAIGradientText.ps1:33-48` (consumed at `Format-GenAITuiHeaderPanel.ps1:70`) | Memoize the static (Phase < 0) result keyed on `"$Text|$($From -join ',')|$($To -join ',')"`; never cache the animated path. | The wordmark gradient is byte-identical every frame (endpoints set once at loop init, never mutated). ~0.45ms/call × N lines/reply + every keystroke → cache lookup is ~0.001ms. |
| 9 | `Private/Limit-GenAIHistory.ps1:72-75` | Replace the `$result += $Messages[$i]` reassembly loop with a `[List[object]]` + `.Add`; `return $result` (caller's `@(...)` flattens identically). | O(n²) → O(n) on the per-turn outbound path. (File has a UTF-8 BOM — edit text only.) Small absolute gain but free and on a real path. |
| 10 | `Private/Invoke-GenAITuiLoop.ps1:113-120` | Move the `$cmdMeta` rebuild + `$ctx` construction to *after* the `if ($action.Type -eq 'None') { continue }` early-out. Keep `$ctx.History` fresh per turn. | Skips a ~46-entry hashtable rebuild + `Get-Location` on every mouse-move/key-up/'None' event. **Do not** hoist above the loop gated on `$genAITuiForceRepaint` — `Invoke-GenAIHotReload` does *not* set that flag, so the dropdown metadata would go stale after `/reload`. The move-after-early-out is the safe version. |

---

## 3. Findings by Subsystem

Severity/hotness/confidence are carried from the confirmed adversarial verification. **Bold "⚠ behavior"** marks fixes that are *not* purely behavior-preserving and need care.

### tui-render

- **[high · hot · high] `Get-GenAITuiFrame.ps1:64-68` — Full conversation buffer re-wrapped every frame (O(N)/frame, O(N²)/streamed response).** Line 64 unconditionally runs `$vis = @(ConvertTo-GenAITuiVisualLine -Lines $State.Lines -Width $contentW)`, wrapping all ≤5000 logical lines into per-row hashtables, then windows to ~viewH rows. Called per keystroke and, critically, once per streamed line via the `$appendLine` closure → quadratic per reply. **Fix:** version-keyed `$State.VisCache` for the keystroke case **plus** incremental append-wrap in `Add-GenAITuiLine` for streaming (re-wrap only the new line; invalidate/rebase on cap-trim). The simple version cache alone does *not* fix streaming because each appended line bumps the version. Add tests asserting cached/incremental rows are `-ceq` to a fresh `ConvertTo-GenAITuiVisualLine` for empty, multi-wrap, segmented, and post-trim lines.

- **[low · hot · high] `Format-GenAITuiHeaderPanel.ps1:69-73` — Wordmark gradient recomputed per-char every frame despite being immutable.** Same root as the colorizer finding below; ~17-char loop per frame. **Fix:** precompute `Header.WordmarkColored` once after endpoints are set; keep the live `Get-GenAIGradientText` fallback for test purity. Gate the cache on `(version, from, to)`.

### tui-loop-state

- **[high · hot · high] `Update-GenAITuiState.ps1:34` + loop `75-88,103-108` — Drag-select re-wraps the entire scrollback twice per mouse-move.** Each `SelectExtend` calls `$getVis` (full buffer wrap) just to map one cell back to a buffer position, then the render re-wraps the same unchanged buffer in `Get-GenAITuiFrame`. The idle auto-scroll branch re-fires `SelectExtend` every 100ms at a viewport edge with no user input. **Fix:** share the version-keyed `VisCache` (key on a monotonic `LinesVersion`, **not** `Lines.Count`).

- **[medium · hot · high] `Invoke-GenAITuiLoop.ps1:113-118` — Per-event rebuild of the full slash-command metadata map for events that never use it.** Walks the ~50-command registry + `Get-Location` on every non-null event, but only EditorKey/CompletionAccept consume it. **Fix:** build `$cmdMeta` lazily / move after the `'None'` early-out; keep history snapshot fresh. (See quick win #10 for the `/reload` staleness caveat.)

### tui-input-autocomplete

- **⚠ behavior [low · warm · high] `ConvertTo-GenAITuiCapturedLine.ps1:64-80` — Per-item `Out-String` in the captured-line converter.** Each ErrorRecord/non-info object pays a separate `Out-String` pipeline and loses batch table auto-sizing. Common case (InformationRecords/Write-Host) takes the cheap branch, so impact is bounded. **Fix (optional):** batch only *contiguous homogeneous* runs (`$group | Out-String`); heterogeneous runs must stay per-item or formatting changes — that's the behavior risk.

- **[low · warm · medium] `Get-GenAITuiPathComplete.ps1:62-65` — `Sort-Object` sorts the whole directory before `Select-Object -First $Max` during live `@`-path completion.** Per-keystroke only while typing a resolvable `@` token. `Get-ChildItem` dominates; the full sort of a set that's truncated to 20 is the waste. **Fix:** `foreach` + `.StartsWith($leaf, OrdinalIgnoreCase)` into a `[List]`, sort once (dirs-first then name), take `$Max`. Do **not** add a cross-keystroke directory cache (staleness regression).

- **[low · warm · high] `Get-GenAIReverseSearchMatch.ps1:31` — `$h = @($History)` re-wraps an already-typed `[string[]]` per reverse-search keystroke.** Bounded few-hundred-entry history; scan loop is already optimal. **Fix:** drop `@()`, index `$History` directly; optionally drop the redundant `@($Context.History)` wraps at `Update-GenAITuiState.ps1:184/196/205`.

- **[low · hot · high] `Get-GenAITuiAutocomplete.ps1:51-59` — Slash-command autocomplete uses `Where-Object | Sort-Object | ForEach-Object` over the whole command set per keystroke.** Guarded by `^/(\S*)$`, so only while typing a slash command; N≈45-50. **Fix:** single `foreach` into a `[List]` + `[Array]::Sort` with `OrdinalIgnoreCase`; compare with `StartsWith(OrdinalIgnoreCase)` against the original (non-lowered) match to drop the `.ToLower()` alloc.

### line-editor

- **⚠ behavior [low · warm · high] `Step-GenAILineEditor.ps1:107-139` — Tab rebuilds + sorts the command-name list on every Tab.** `Sort-Object -Unique` over ~50-60 names then a `Where-Object {$_.ToLower().StartsWith(...)}` pipeline, sorted again on multi-hit. Tab is rare → warm, not hot. **Fix:** `foreach` + `StringComparison::OrdinalIgnoreCase`, dedup via a case-insensitive `HashSet` (matches `Sort-Object -Unique` semantics), sort once. **Do not cache across keystrokes** — `/reload` and skill load mutate the command set; a naive case-sensitive `HashSet` would also change dedup behavior.

- **⚠ behavior [low · cold · high] `Get-GenAIVimMotion.ps1:40-48,100` — Per-character regex (`-match '\s'`/`'\w'`) in the vim motion classifier.** Opt-in vim, motion-keys-only, single-line buffer. **Fix:** `[char]::IsWhiteSpace` / `[char]::IsLetterOrDigit($ch) -or $ch -eq '_'`. Note `\w` ≠ `IsLetterOrDigit||'_'` for exotic Unicode (connector punctuation/combining marks) — identical for ASCII/common input only.

- **[low · cold · high] `Get-GenAIVimMotion.ps1:40-91` — Scriptblock invocation (`& $cls`) per character on the motion path.** Combine with the above: inline the classification into the `$nextStart`/`$prevStart`/`$wordEnd` while-conditions so there's no `& $cls` per character. Keep the outer scriptblocks (their `&` cost is once-per-motion).

### streaming

- **[low · hot · high] `ConvertTo-GenAIStreamLine.ps1:38-79` — Three scriptblock closures allocated on every stream chunk.** `$emitNormal`/`$renderTable`/`$consume` are built unconditionally before the while loop; the common no-newline chunk never uses them. Allocation micro-pressure (gen0), not algorithmic. **Fix:** guard all three behind `if ($buf.Contains([char]10) -or $Flush)`. The guard's extra `Contains()` is negligible. The closures mutate `$lines`/`$tbl` by capture, so the guard (not module-level hoisting) is the safe form.

- **[medium · hot · high] `ConvertTo-GenAIStreamLine.ps1:33-34` — `Test-GenAIColorSupported` host/env probe runs on every stream chunk.** Line 34 does an `$env` read + `[Console]::IsOutputRedirected` + `$Host.UI.RawUI` walk per chunk; `$width`/`$ascii` are consumed *only* inside `$renderTable` (table blocks, rare). **Fix:** move both into the same newline-or-flush guard so no-newline chunks skip the probe entirely.

### colorizer-format

- **[medium · hot · high] `Get-GenAIGradientText.ps1:33-48` — Static wordmark gradient recomputed on every TUI frame.** ~0.45ms/call regenerating a byte-identical ANSI string N times per streamed reply (frame is composed *before* the row diff, so the diff doesn't save the gradient work). **Fix:** memoize the static (Phase < 0) case keyed on text + endpoints; never cache the animated path.

- **⚠ note [low · hot · high] `Get-GenAILineColor.ps1:29-31` — Bold-detection regex rebuilt from char codes per line.** Diagnosis real, but the originally-proposed `$rx.IsMatch` fix **regresses** (benchmarked slower than native `-match` due to .NET instance-method marshaling). **Correct fix:** literal `if ($Line -match '\*\*.*?\*\*')`; drop `$star`/`$slash`. The char-built pattern equals `\*\*.*?\*\*` exactly.

- **[low · hot · high] `Get-GenAIInlineSegment.ps1:30-33` — Inline-segment alternation regex re-evaluated per line via a literal pattern.** `[regex]::Matches(str, pat)` uses the static cache (a lookup, not a fresh compile), but a hoisted compiled instance is measurably faster (~0.008ms/call). **Fix:** `$script:genAIInlineRegex = [regex]::new('...', Compiled)`; prefer `\uXXXX` escapes for the glyph set.

- **⚠ split-verdict [low · warm · high] `Format-GenAITable.ps1:57-64` — Array `+=` growth + duplicate cell parsing.** The `+=`→`[List]` claim is **refuted**: at colCount 2-6, `+=` is far faster than `[List].Add+.ToArray()` (94ms vs 5994ms/50k) — the List rewrite would regress. The **real** issue: `$plainOf` (a `Get-GenAIInlineSegment` regex pass) runs per cell in the width pass *and* again in `cellSegs` (~3× per cell). **Fix:** parse each cell's segments once into `@{Plain;Segs}`, reuse both; keep `+=`.

- **[low · cold · high] `Format-GenAITable.ps1:68-78` — `Measure-Object` for Sum/Maximum inside the width-fit shave loop.** Only runs in the table-too-wide overflow branch; `-Maximum` re-scanned every iteration. ~70× slower than `foreach` accumulation (3135ms vs 44ms/50k) but cold. **Fix:** `foreach` sum; track `$excess` directly; single-`foreach` max.

### chatturn-rest-history

- **[low · warm · high] `Limit-GenAIHistory.ps1:72-75` — Array `+=` in the reassembly loop (O(n²)).** Runs once per turn, only on the over-budget branch (so N is already large), but behind a multi-second network call. **Fix:** `[List[object]]` + `.Add`; `return $result` (no leading comma). Caller's `@(...)` flattens identically. (UTF-8 BOM — text-only edit.)

### git-codec-store

- **[high · warm · high] `GenAIGitResolve.ps1:22-34` — Object fetch path has no pack/idx byte cache.** `Get-GenAIGitObject` is the per-object choke point (tree walk, log DAG, status). Falls through to `Get-GenAIGitPackObject` which `ReadAllBytes` the whole `.pack` and `.idx` on *every* call. `/git log 15` re-reads the pack ~264× (~220MB) here because the DAG is fully walked *before* `-Max` truncates. **Fix:** the shared `Get-GenAIGitFileBytesCached` (path + `LastWriteTimeUtc` + length); route pack/idx reads through it. Optionally memoize the parsed idx fanout/offset tables.

- **[low · warm · high] `GenAIGitCodec.ps1:16-19` — `[SHA1]::Create()` per call instead of the static one-shot.** Hit per index entry in status (~414 files here). Dominated by the `ReadAllBytes` of each working file, not the SHA1 init. **Fix:** `[System.Security.Cryptography.SHA1]::HashData($framed)`; drop the try/finally. Apply to `GenAIGitIndex.ps1:87` only after confirming it's a one-shot `ComputeHash` (not incremental).

- **⚠ behavior [low · warm · medium] `GenAIGitLooseStore.ps1:27-29` — `Test-Path` then `ReadAllBytes` (two FS round-trips per object).** Cheap relative to the pack re-read; deprioritize behind the pack cache. **Fix (if applied):** narrow typed catch `catch [IO.FileNotFoundException],[IO.DirectoryNotFoundException] { return $null }` — verified to match through PowerShell's `MethodInvocationException` unwrap. **Do not** widen to a blanket `catch` (would mask zlib/corruption errors). Edge cases `Test-Path` swallowed but the typed catch won't (path → directory, access-denied) are essentially impossible for a 38-hex loose-object name.

### git-packfiles

- **[high · warm · high] `GenAIGitPackReader.ps1:96-111` — Whole `.pack` re-read (`ReadAllBytes`) on every object lookup.** The dominant packfile cost. Per object: `Get-ChildItem` the pack dir, full `.idx` read per idx, full `.pack` read on a hit. `-Max` does not bound it (log walks the full DAG first). **Fix:** the shared byte cache; MemoryMappedFile seek-and-decode is the long-term endgame for huge packs (cache the byte[] for idx/small packs).

- **[medium · warm · high] `GenAIGitPackIndex.ps1:22` — Every `.idx` fully re-read per object-offset lookup.** Up to N×K full idx reads of immutable content. Largely subsumed by the pack-cache fix; idx is smaller, so marginal gain beyond it is moderate. **Fix:** route line 22 through `Get-GenAIGitFileBytesCached`; optionally memoize the parsed `@{Bytes;N;NamesStart;OffTableStart}`.

- **[low · warm · high] `GenAIGitPackReader.ps1:60` — `$typeNames` hashtable rebuilt on every (recursive) call.** 4-entry map, churned per delta-base recursion. **Fix:** hoist `$script:GenAIGitPackTypeNames` at file load, or a `switch`. (Same module scope → `$script:` visible.)

- **[low · warm · high] `GenAIGitPackReader.ps1:102` — `Get-ChildItem` enumerates the pack dir on every object lookup.** **Fix:** `[IO.Directory]::EnumerateFiles($packDir,'*.idx')` (skips `FileInfo` construction), or cache the idx path list per `packDir` keyed by dir mtime. Order-independent (id lives in exactly one pack, loop returns on first hit).

### git-index-tree-status

- **[high · warm · high] `GenAIGitIgnore.ps1:99-118` — `Test-GenAIGitIgnored` reloads ALL `.gitignore` rules (full recursive scan + regex recompile) on every call.** One status pass rebuilds the rule set N+1 times, each a full `Get-ChildItem -Recurse`. The 30s probe throttles *how often* a pass runs, not the per-path reloads *inside* one pass. **Fix:** thread an optional `[object[]]$Rules` param (with `[AllowEmptyCollection()]`) from `Get-GenAIGitWorkingFile`'s already-computed `$rules`. Standalone test call sites keep working via the `$null` fallback.

- **[medium · warm · high] `GenAIGitIgnore.ps1:54-57,90,94` — Compiled gitignore patterns stored as strings, recompiled on every `-match`.** Distinct patterns evict each other from the .NET MRU cache. **Fix:** store `[regex]::new(...)` (no `Compiled`, no `CultureInvariant` — both are no-ops/cost here) and call `.IsMatch`. Land the rule-load fix first so build-once actually pays off.

- **[medium · warm · high] `GenAIGitStatus.ps1:8` — `$hasRules` via `@(...).Count` discards an expensive rule build.** The callee already returns a materialized array; the waste is *discarding* it, not materialization. **Fix:** same single edit as the high finding above — capture `$rules`, thread `-Rules`. (Do not implement in isolation; alone it removes only 1 of N+1 builds.)

### git-porcelain

- **[medium · warm · high] `GenAIGitDiff.ps1:67-69` — `Get-GenAIGitDiff` re-reads and re-parses the entire index per path.** Called once per changed path in two loops (`/git diff` dispatcher and the git-diff skill context → AI review). O(paths × trackedEntries). **Fix:** build the index `path→id` map once in the callers; add an optional `-OldId`/`$IndexMap` param; keep the `-replace '\\','/'` normalization identical for key matching.

- **[high · warm · high] `Get-GenAIGitStagedDiff.ps1:12-13,19-29` — Per-object `Get-GenAIGitObject` in loops re-read packfiles each time.** HEAD-tree blob + index blob per staged file + tree expansion, each a full pack read on a packed repo. The `/git commit` AI-draft and git-diff-staged skill path. **Fix:** the shared pack-bytes cache (root cause); cheapest stopgap is to memoize fetched blob `Content` by id within the one call.

- **[medium · warm · high] `GenAIGitCheckout.ps1:11-18` — `Restore-GenAIGitTree` fetches each blob through the full-packfile-read store.** Reloads the whole pack once per restored file. **Fix:** the shared cache; the per-file `WriteAllBytes` is unavoidable real work.

### sessions-persistence

- **[low · warm · high] `Import-GenAISession.ps1:28-29` — O(n²) `+=` normalizing Messages on session load.** Runs on `/session switch`, startup resume, and fanned out per session by `Get-GenAISessionList` (sidebar/listing). Event-driven, not per-frame. **Fix:** array-capture `$messages = @(foreach ($m in @($obj.Messages)) { @{ role=[string]$m.role; content=[string]$m.content } })`. Keep the `@($obj.Messages)` wrap for single-element/`$null` safety.

### checkpoints-apply

- **⚠ behavior [medium · warm · high] `New-GenAICheckpoint.ps1:13-15` — Working tree enumerated twice per checkpoint save.** Line 13 counts files, line 15's `Save-GenAIWorkspaceSnapshot` walks the same tree again. Each walk is expensive due to the per-path ignore-rule reload. **Fix:** add an optional `-Files` param to `Save-GenAIWorkspaceSnapshot` and pass the pre-enumerated list. **Do not** change its return type to `@{Commit;FileCount}` — `Private.WorkspaceSnapshot.Tests.ps1:16` asserts a bare `^[0-9a-f]{40}$` and all engine sites treat the return as the commit-id string. Fix the ignore-rule reload (the dominant cost) first/together.

- **[high · hot · high] `Save-GenAIWorkspaceSnapshot.ps1:14-18` — Per-file `.gitignore` re-scan + rule recompile amplifies the snapshot walk.** Same root as the status finding, but **hot**: `Get-GenAIGitWorkingFile`→`Get-GenAIGitStatus` is driven by *two* recurring 30s TUI probes (header git span + sidebar dirty dot) plus `/git status`, `/git add .`, `/apply`, skill context, and both checkpoint walks. **Fix:** hoist `Get-GenAIGitIgnoreRule` once and thread `-Rules` down — the engine-level root cause behind the whole git-status cluster. Verify against `Private.GitIgnore.Tests.ps1` (check-ignore parity matrix).

- **⚠ behavior [low · cold · high] `GenAICheckpointIndex.ps1:32-39` — Whole checkpoint index (all chat histories) re-read + re-serialized on every save.** O(checkpoints × history) per append; each record embeds a full transcript. Cold path (explicit `/checkpoint save`, `/apply`), small N. **Fix:** the only no-regret tweak is `$nextId = if ($list.Count -gt 0) { [int]$list[-1].Id + 1 } else { 1 }`. **Do not** do the sidecar restructuring — it changes `index.json` schema and breaks readers/restore for a cold-path gain.

- **[low · cold · high] `GenAICheckpointIndex.ps1:32-34` — `ForEach-Object | Measure-Object -Maximum` for next-Id on an already-sorted list.** **Fix:** `$list[-1].Id + 1` (list is ascending). Bundle with the above.

### themes-banner-chrome

- **[low · warm · high] `Get-GenAIConsoleColorTable.ps1:15-32` — Rebuilds 16 hashtables on every call; never cached.** Called per segment/line on the **classic** (non-default) render path only — the default TUI precomputes a `ColorMap`. ~0.049ms/build, ~15-30ms/200-line reply, but dwarfed by ~161ms of terminal IO. **Fix:** lazy `$script:genAIConsoleColorTable` cache (matches the `genAITuiLogoSixel`/`genAIBatteryProbe` pattern). **This upstream fix also resolves the next two findings.**

- **[low · warm · high] `ConvertTo-GenAINearest16.ps1:19` — Re-fetches (rebuilds) the color table per quantization.** Same root cause; no standalone change needed once the table is cached.

- **[low · warm · high] `Get-GenAIThemeConsoleColor.ps1:21-25` — Builds the table twice for a literal/unknown token + array `-contains`.** The common role-token case takes the cached-table path; the `-contains` only fires on the uncommon fallthrough. **Fix:** depend on the cached table; cache a case-sensitive `HashSet[string]` of the 16 names for O(1) membership (default comparer matches the existing `-contains` — do **not** add `OrdinalIgnoreCase`).

### startup-entry

- **[low · hot · medium] `Format-GenAISessionSidebar.ps1:40-45,76-94` — Per-row `& $pad`/`& $fit` closures re-invoked every frame.** Sidebar rebuilt from scratch every dirty frame though Items change only on switch/refresh; the row diff prevents re-emission but not the CPU rebuild. N (session count) tiny. **Fix (lower-risk first):** replace `&`-closures with inline `PadRight`/`Substring`. Only if still hot, memoize in `State.SessionPanel` keyed on Items reference-identity + Selected + Focused + Width + Height (resize must be in the key).

- **[low · cold · high] `Show-GenAISessionPicker.ps1:19-25` — Reads the registry twice and runs N discarded git scans at launch.** `Get-GenAITuiSessionItems` enumerates sessions *and* computes a `Dirty` flag per session via a full `Get-GenAIGitStatus` walk (cold cache at launch), but the picker only consumes Name/WorkingDir/Pinned/Active/LastUsed. **Fix:** build items from a single `Get-GenAISessionList` projection, skipping `Get-GenAITuiSessionItems` so the discarded git scans never run.

### misc-public

- **⚠ behavior [low · warm · high] `Write-GenAIOutput.ps1:27-32` — Per-line full-frame rebuild + sixel re-emit.** `New-GenAIFeature`'s preview loop calls this once *per source line*, rebuilding the whole frame each time (O(N×buffer)). The sixel re-emit is actually cheap (cached string). Warm — only `/buildfeature` and `/apply`, human-gated. **Fix:** batch *only* the uniform-color code-preview loop (`New-GenAIFeature.ps1:342-345`) into one newline-joined `Write-GenAIOutput -Color Gray`. **Do not** batch the diff loop (`357-361`) — its lines carry per-line colors (Green/DarkRed/DarkGray); collapsing them loses the diff coloring.

### sweep-array-append (see Cross-cutting §4)

- `Import-GenAISession.ps1:28-29` (warm), `ConvertTo-GenAISessionRecordFromConversation.ps1:42-46` (cold, one-time migration), `Limit-GenAIHistory.ps1:72-75` (warm), `Invoke-GenAITuiLoop.ps1:142-144` + `Start-GenAIChat.ps1:152-153` (warm, in-memory input history — uncapped, grows for the whole session).

### sweep-pipeline-hotpath

- `Get-GenAITuiAutocomplete.ps1:51-59` (hot, slash-typing only — see autocomplete above).
- **[low · warm · high] `Format-GenAITuiHeaderPanel.ps1:50` — Header `$render` closure uses `ForEach-Object` per row, per frame.** Re-renders at the same cadence as the frame builder (dirty-only, not free-running). **Fix:** `foreach` into a `StringBuilder` (mirrors `Format-GenAISegmentRow`); `Append` with no separator == `-join ''`.
- **⚠ behavior [medium · warm · high] `GenAIGitLog.ps1:29-31` — Sorts the entire DAG with a scriptblock `Sort-Object` before applying `-Max`.** `Date` is `[DateTimeOffset]` (not `[datetime]` as originally claimed — fix still valid). **Fix:** `[Array]::Sort($arr, [Comparison[object]]{ param($a,$b) $b.Date.CompareTo($a.Date) })`, then slice with the existing `if ($Max -gt 0 -and $arr.Length -gt $Max)` guard. **Care:** `[Array]::Sort` is not stable; equal-Date commits may reorder (acceptable — ids differ, prior order was DAG-traversal). Verify `Private.GitLog.Tests.ps1` / `Private.GitPackIntegration.Tests.ps1`.

### sweep-regex-reuse

- **[high · warm · high] `GenAIGitIgnore.ps1:56,90,94,104`** — the highest-impact instance (string-stored rule regex recompiled per path×rule + full rule-set rebuilt from disk per call). Two independent fixes: precompile to `[regex]` + `.IsMatch`, and hoist rule loading via `-Rules`. Keep the `Sort-Object { $_.DirectoryName.Length }` ordering (last-match-wins semantics).
- **[low · warm · high] `GenAIGitCodec.ps1:53,19` + `GenAIGitIndex.ps1:20` + `GenAIGitPackIndex.ps1:72` + `GenAIGitPackReader.ps1:81`** — hex SHA via `[BitConverter]::ToString(...) -replace '-',''`. **Fix:** `[Convert]::ToHexStringLower($bytes[,start,20])` (confirmed present on .NET 10; avoids the extra `.ToLowerInvariant()`; drops the regex entirely). Byte-identical lowercase hex.
- `Get-GenAIVimMotion.ps1:44,46,100` (cold — see line-editor).
- **[medium · hot · high] `Get-GenAIInlineSegment.ps1:30,33` + `Get-GenAILineColor.ps1:30-31`** — per-rendered-line alternation/bold regex. **Fix:** hoist `$script:GenAIInlineRx` (Compiled) and `$script:GenAIBoldRx`; functions are module-scoped so `$script:` is `/reload`-safe.

### sweep-file-io

- **[medium · warm · high] `GenAIGitPackReader.ps1:96-111`** and **[medium · warm · high] `GenAIGitPackIndex.ps1:18-54,65-67`** — duplicate confirmations of the pack/idx re-read root cause from a file-IO lens. Same `$script:genAIPackCache`/`$script:genAIIdxCache` (mtime + length keyed) fix; co-locate and invalidate together so a repack drops both. Confirmed repo state: HEAD commit + top-level tree are currently *loose* (662 loose objects), so the pack reader is barely touched *today* — the cost materializes after `git gc` / on fresh clones (the common steady state).

---

## 4. Cross-Cutting Patterns (single-sweep PR candidates)

These recur across many files and are cleanly addressable in dedicated sweep PRs.

### A. No byte-cache in the git object store (the dominant theme)
One `Get-GenAIGitFileBytesCached` helper (path + `LastWriteTimeUtc.Ticks` + length) fixes all of these:
- `GenAIGitPackReader.ps1:106` (pack read), `GenAIGitPackIndex.ps1:22` (idx read), `GenAIGitResolve.ps1:22-34` (dispatch layer), `Get-GenAIGitStagedDiff.ps1:12-29`, `GenAIGitCheckout.ps1:11-18`, `GenAIGitPackReader.ps1:102` (dir enumeration via `EnumerateFiles`).

Behavior-preserving: pack/idx content is immutable for a given (path, mtime, len). Bound memory or clear on repo switch.

### B. `.gitignore` rule reload + string-pattern recompile (the second theme)
- `GenAIGitIgnore.ps1:104` (per-call reload) → thread `-Rules` from `Get-GenAIGitWorkingFile`; touches `GenAIGitStatus.ps1:8,18,20` and the `Test-GenAIGitIgnored` signature.
- `GenAIGitIgnore.ps1:56,90,94` (string→`[regex]` + `.IsMatch`).
- Land the reload fix first so the precompiled regex objects are built once.

### C. `+=` array growth in loops
Replace with `[List[T]]` + `.Add` then `.ToArray()` (or array-capture `@(foreach ...)`), preserving the documented plain-array return contract at every call site:
- `Limit-GenAIHistory.ps1:72-75` (warm) · `Import-GenAISession.ps1:28-29` (warm) · `ConvertTo-GenAISessionRecordFromConversation.ps1:42-46` (cold) · `Invoke-GenAITuiLoop.ps1:142-144` + `Start-GenAIChat.ps1:152-153` (warm, uncapped in-memory input history).
- **Exception:** `Format-GenAITable.ps1:57-64` — `+=` is *faster* than `[List]` at colCount ≤ 6; **leave the `+=`**, fix the duplicate cell parsing instead.

### D. Per-line/per-frame regex compilation → hoisted compiled instances
- `Get-GenAIInlineSegment.ps1:30` · `Get-GenAILineColor.ps1:29-31` (literal `-match`, not `.IsMatch`) · `GenAIGitIgnore.ps1:56`.

### E. Hex encoding via `BitConverter.ToString -replace`
- `GenAIGitCodec.ps1:53,19` · `GenAIGitIndex.ps1:20` · `GenAIGitPackIndex.ps1:72` · `GenAIGitPackReader.ps1:81` → `[Convert]::ToHexStringLower`.

### F. Per-event/per-frame redundant work in the TUI loop
- Wrap-map re-computation (`Get-GenAITuiFrame.ps1:64`, `Update-GenAITuiState.ps1:34`) → version-keyed `VisCache`.
- `cmdMeta`/`ctx` rebuild (`Invoke-GenAITuiLoop.ps1:113-120`) → after the `'None'` early-out.
- Static gradient (`Get-GenAIGradientText.ps1`) and color table (`Get-GenAIConsoleColorTable.ps1`) → lazy `$script:` caches.

---

## 5. Deliberately Out of Scope / Accepted

- **Intentionally-untested files** (per project test conventions) were not flagged for perf: `Convert-PDFtoMD` (Word COM automation) and `Invoke-LatencyTest` (ICMP). Their cost is inherent to the external subsystem they drive.
- **Cold startup paths** were considered and accepted as-is:
  - `PowerGenAI.psm1:19-24` dot-sources 187 files (145 Private + 42 Public) at import/`/reload`. The tokenize+parse+compile cost is intrinsic to the source layout; the two `Get-ChildItem` scans are negligible beside it. Not worth restructuring.
  - `Get-GenAIBatteryStatus.ps1:22-23` calls `Add-Type -AssemblyName` on each probe, but the probe is 30s-throttled and `Add-Type` short-circuits after first load. Must stay inside `try` for non-Windows hosts.
- **Intentional immutable-reducer allocation** (`Get-GenAIEditorState.ps1:36-43`, the per-keystroke 12-key state hashtable rebuild) is an accepted design cost, negligible against the ReadKey round-trip — the original finding itself recommended no change.

### Addendum 2026-07-25 — relevance recall re-tokenizes the store every turn (accepted)

`Select-GenAIRecalledMemory` calls `Get-GenAIMemoryScore` per candidate, and each call re-tokenizes that fact's `Triggers`, `Name`, `Description`, and `Body` to rebuild its field-weight map — on **every turn**, even though those fields only change when a memory is written. Cost is linear in store size. Review measured **21 ms at 10 facts, 101 ms at 100, 194 ms at 300**; independently re-measured on the fix branch (warmed, 3 runs, ~520-char bodies) at **6-10 ms / 51-52 ms / 151-228 ms** — same order of magnitude, same conclusion.

Deliberately **not** optimised. Recall runs once per turn, immediately before a network round-trip of 1-30 s, and realistic stores are tens of facts — ~10 ms is invisible there, and it is only at implausible sizes (300+) that it approaches a fifth of a second. Adding a cache now would buy nothing measurable and would add a second thing that must be invalidated correctly.

The natural fix when a store ever gets that large: cache each fact's weight map alongside the record in `Import-GenAIMemoryStore` (which already parses every file into `$script:GenAIMemory`), and invalidate it at exactly the points `$script:GenAIMemoryIndex` is already invalidated — every write path, `/reload`, and `Switch-GenAISessionTo`. Recorded here so the next audit re-derives neither the measurement nor the conclusion.

---

## 6. Appendix: Rejected Findings (37)

Dismissed as false positives, cold-path/tiny-N micro-optimizations, or claims refuted on benchmark/platform grounds. Listed for coverage transparency.

| File:line | Title (abridged) | Why dismissed |
|-----------|------------------|---------------|
| `Format-GenAITuiHeaderPanel.ps1:50` | Header `ForEach-Object` per row/frame | Real but ~25 iterations/frame, microseconds; micro-opt (a *separate* sweep entry kept it as low — this duplicate rejected). |
| `Get-GenAITuiFrame.ps1:64` | Redundant `@()` wrap re-copies visual array | Shallow ref-copy; dominated by the wrap it wraps; subsumed by the VisCache fix. |
| `Get-GenAITuiAutocomplete.ps1:44-49` | `$meta` rebuilt/copied per slash keystroke | Reference copies, sub-µs; utterly dominated by the loop-level `cmdMeta` rebuild. |
| `Get-GenAITuiAutocomplete.ps1:51-59` | Candidate select via pipelines per keystroke | Slash-typing only, N≈50, <1ms; negligible (the *sweep* variant was kept; this hot-labeled one rejected). |
| `Get-GenAIEditorState.ps1:36-43` | Per-keystroke state hashtable rebuild | Author recommends no change; intentional immutable design; negligible vs ReadKey. |
| `Get-GenAILineColor.ps1:29-31` | Bold pattern rebuilt from chars | Warm not hot (per-line); .NET caches the compiled regex; readability nit. |
| `Limit-GenAIHistory.ps1:31-34,44-49,57-69` | Scriptblock estimator per message | Once/turn behind network; dominated by `[string]$content` measure; "3× walk" overstated. |
| `Get-GenAIContextMeter.ps1:25-27` | Scriptblock estimator per message | Cold — only the manual `/context` command; *not* in the header path (grep confirms). |
| `Invoke-GenAIChatTurn.ps1:41,45,83,134` | Array `+=` of history per turn | O(n) not O(n²), once/turn behind network; List-reuse risks aliasing/type regressions. |
| `GenAIGitPackIndex.ps1:71-73` | Hex-encode per candidate in resolve | Cold — abbreviated-id path only (full ids early-return); tiny N. |
| `GenAIGitPackReader.ps1:81` | ref-delta base id hex-encode | Cold — ref-deltas rare; once per such object. |
| `GenAIGitIgnore.ps1:85-91,109-114` | Ancestor-walk array slices/string re-join | O(D²) but D = path depth (~2-6); negligible vs the recursive scans. |
| `GenAIGitIgnore.ps1:39-44` | `Where-Object`/`Sort-Object` over recursive enum | N = `.gitignore` file count (1-5); the recursive scan itself is the real cost (covered elsewhere). |
| `GenAIGitLog.ps1:29-30` | Sort by scriptblock vs property | Cold, tiny N; the *sweep* variant (`[Array]::Sort` comparer) was kept instead. |
| `GenAIGitDiff.ps1:24` | Non-short-circuit `Where-Object` for "any change" | O(m+n), cheaper than the LCS table that ran just before it. |
| `GenAIGitBranch.ps1:24` | O(n×m) packed-ref dedup | Cold `/git branch`; branch counts tiny. |
| `ConvertTo-GenAISessionRecordFromConversation.ps1:42-46` | `+=` migration | Cold one-time idempotent migration (kept as a *sweep* completeness entry; perf-rejected). |
| `Get-GenAISessionList.ps1:29-34` | `Sort-Object` re-parses `[datetime]` per compare | N = session dirs (handful); dwarfed by the `ConvertFrom-Json` IO before it. |
| `Import-GenAIInputHistory.ps1:20-21` | `Where-Object` blank-line filter | Cold, ≤500 entries; proposed `.Split` rewrite would corrupt CRLF (`\r`). |
| `GenAICheckpointIndex.ps1:43-48` | `Where-Object|Select -First 1` no early-break | Cold `/checkpoint restore|rm`, ~5 records; sub-µs. |
| `Test-GenAIFeatureBody.ps1:178-323` | AST walked 9× | Cold — `/buildfeature`, ≤3-5×/invocation behind network+human gate; tiny bounded AST. |
| `Test-GenAIFeatureBody.ps1:231-246` | `Where-Object` scans of `$paramNames` | Cold; handful of commands; proposed break loses 0-vs-1 distinction. |
| `Test-GenAIFeatureBody.ps1:117-323` | `$issues`/`$warnings` `+=` | Cold, 0-10 items; churn for no measurable gain. |
| `New-GenAIFeature.ps1:342-345` | Preview one `Write-GenAIOutput`/line | Cold, human-paced; per-line numbering/color is the intent (the *frame-rebuild* aspect was kept under misc-public). |
| `Test-GenAIFeatureBody.ps1:43-115` | Inline regex literals re-parsed | Cold; .NET static cache; maintainability nit. |
| `Get-GenAIBatteryStatus.ps1:23` | `Add-Type` per probe | 30s-throttled; `Add-Type` idempotent/cheap after first load; author says "leave as-is". |
| `Get-GenAISkillContext.ps1:56-64` | repo-tree enumerates `.git` before filter | **Premise false on Windows** — `Get-ChildItem -Recurse` (no `-Force`) skips hidden `.git`; proposed `EnumerateFiles` would *regress* (walks all 940 `.git` files). |
| `Get-GenAIRole.ps1:98-108` | `Get-GenAIRoleList` re-reads each role file | Cold `/role` listing; N≈2-5; µs. |
| `Import-GenAISkill.ps1:44,73` | `$loaded += ` in discovery loop | Cold — module load / `/reload`; N≈3. |
| `Format-GenAISessionSidebar.ps1:68` | `Where-Object` count on render path | Overflow branch only, N = session count (tiny); dwarfed by the full sidebar rebuild (kept separately). |
| `Start-GenAIChat.ps1:152-156` | Classic-loop history `+=` + full re-save/line | Cold, deprecated classic mode, ≤500 cap at human cadence (the *sweep* in-memory `+=` entry covers the live path). |
| `Get-GenAIPersistenceTriage.ps1:20-45` | `+=` rows in loops | Cold — one `/triage-persistence`; N≈10-50; behind registry IO + AI call. |
| `Get-GenAIEventTriage.ps1:22-50` | `+=` rows in nested loops | Cold — one `/triage-events`; N≤120; behind 4 `Get-WinEvent` + AI call. |
| `Get-GenAIContextMeter.ps1:25-30` | Scriptblock + double `@()` | Cold `/context`; "3×" overstated (2× actual); µs. |
| `Add-GenAIAttachment.ps1:50` | `-split` to count lines | Cold one-shot `/attach`; ≤200KB split GC'd immediately. |
| `PowerGenAI.psm1:19-24` | 187 files dot-sourced at import | Cold; parse/compile cost intrinsic to source layout; unavoidable without restructuring. |
| `Get-GenAIBatteryStatus.ps1:22-23` | `Add-Type` per throttled refresh | 30s throttle + CLR assembly caching; author flags as "borderline, not a real hotspot". |

---

**Bottom line:** ship two focused PRs — (1) the git object-store byte-cache + `.gitignore` rule-hoist + regex precompile (themes #1 and #2, ~14 findings, all high/medium and behavior-preserving), and (2) the TUI wrap-cache + per-chunk/per-frame guards (theme #3). Those two cover essentially all the measurable impact. The `+=` / hex-encode / pipeline-in-loop sweep is a clean third PR for hygiene but is not where the wall-clock lives.