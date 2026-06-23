# TUI Render Performance — Design

**Date:** 2026-06-23
**Status:** Approved (brainstorm). Next: implementation plan (writing-plans).
**Source:** PR #3 of the performance audit (`docs/perf-review-2026-06-22.md`), theme #3 (TUI render). PRs #1 (git engine) and #2 (warm paths) are merged.

## Problem

Both the render path (`Get-GenAITuiFrame`) and the scroll/drag reducer (`Update-GenAITuiState`'s
`$getVis`) re-wrap the entire conversation buffer (up to 5000 logical lines) into visual rows on
every event, via `ConvertTo-GenAITuiVisualLine`. So every keystroke re-wraps the whole buffer, a
drag re-wraps it twice per mouse-move, and streaming an AI reply re-wraps it once per emitted line
(O(N^2) over the buffer). None of this changes what is written to the console - it is pure CPU - but
it is the dominant interactive-latency cost in a large session.

This work optimizes the **frame/wrap computation only**. It does NOT touch `Invoke-GenAITuiRender`'s
console-write path (the site of the open, unrelated `ERROR_NOACCESS` AV bug); changing that path
without a root cause would be guess-fixing.

## Goals

- Cache the buffer's visual-row wrap so unchanged-buffer events (keystroke, drag, scroll) reuse it.
- Maintain that cache incrementally on append (and on the 5000-line cap-trim) so streaming a reply is
  O(N), not O(N^2), while the buffer is below the cap.
- Keep the cached wrap byte-identical to a fresh `ConvertTo-GenAITuiVisualLine` at all times.
- Fold in the small, independent render-path CPU wins (stream-line chunk guard, gradient memo,
  inline-segment regex hoist, header StringBuilder).
- Preserve all rendering behavior exactly; keep the pure TUI suites green and add equivalence tests.

## Non-goals

- Any change to `Invoke-GenAITuiRender` or the console-write mechanism (the AV-bug site).
- The `cmdMeta`/`ctx` reorder in `Invoke-GenAITuiLoop` (CI-untested loop glue; deferred).
- O(1) trim handling via relative line-index offsets (deliberately rejected - see Decisions #3).
- Fixing or diagnosing the AV bug (separate, on-box investigation).

## Decisions (resolved in brainstorm)

1. **Scope = Option A + B** - the read-cache (A) AND incremental append/trim maintenance (B).
2. **A shared per-line wrap helper is the correctness linchpin.** Extract the per-line wrap into one
   function used by BOTH the full wrap and the incremental append, so an incrementally-appended row is
   byte-identical to a full re-wrap by construction.
3. **Trim handling is O(rows), not O(1).** On the 5000-line cap-trim, the cache drops the trimmed
   lines' front rows and decrements the remaining rows' `LineIndex`. This keeps cached rows' `LineIndex`
   absolute (identical to a fresh wrap) at the cost of an O(rows) pass per trimmed append. The O(1)
   relative-base-offset alternative is rejected: it would make cached rows carry relative indices and
   break the "cached rows == fresh wrap" identity that keeps the cache safe. Net effect: O(N) streaming
   below the cap; ~O(N)/line (comparable to today, never worse) while pinned at the cap.
4. **Cached rows are read-only** (no consumer mutates them), so the cache may return shared references.

## Architecture

### The per-line wrap helper (linchpin)

Extract `Get-GenAITuiVisualRowsForLine -Line <hashtable> -LineIndex <int> -Width <int>` ->
`hashtable[]`: wraps ONE logical line (`@{ Text; Color; Segments? }`) into its visual rows
`@{ LineIndex; CharStart; Length; Text; Color; Segments? }`, hard-wrapping at `Width`, exactly as the
current loop body of `ConvertTo-GenAITuiVisualLine` does (including the empty-line row and the segment
slicing). `ConvertTo-GenAITuiVisualLine` is rewritten to loop over `Lines` calling this helper - its
output is unchanged (guarded by the existing visual-line tests). The incremental append uses the same
helper, guaranteeing identical rows.

### Cache state

Two new fields on the TUI state (initialized in `Invoke-GenAITuiLoop`'s state setup):
- `LinesVersion = 0` (int) - bumped once per `Add-GenAITuiLine` call.
- `VisCache = $null` - lazily set to `@{ Version; Width; Rows }` where `Width` is the `contentW` the
  rows were wrapped at and `Rows` is the wrapped `hashtable[]`.

`contentW` is `Get-GenAITuiContentWidth -State $State` (captures `State.Width` and sidebar
visibility/width) - the same width both readers already use.

### Read protocol (Get-GenAITuiFrame + Update-GenAITuiState `$getVis`)

Replace each bare `@(ConvertTo-GenAITuiVisualLine -Lines $State.Lines -Width $w)` with a cache-aware
lookup (a shared helper `Get-GenAITuiVisualLines -State $State -Width $w`):
- If `$State.VisCache` exists and `VisCache.Version -eq $State.LinesVersion` and `VisCache.Width -eq $w`
  -> return `VisCache.Rows`.
- Else recompute `@(ConvertTo-GenAITuiVisualLine -Lines $State.Lines -Width $w)`, store it as
  `$State.VisCache = @{ Version = $State.LinesVersion; Width = $w; Rows = $rows }`, and return it.

This delivers Option A (keystroke/drag/scroll hits) and primes the cache for incremental extension.

### Append protocol (Add-GenAITuiLine - the sole State.Lines mutator)

After the existing `.Add($line)` and ScrollOffset bookkeeping, and AROUND the existing cap-trim:
1. Compute `$contentW = Get-GenAITuiContentWidth -State $State`.
2. Determine whether the cache can be extended: `VisCache` exists AND `VisCache.Width -eq $contentW`
   AND `VisCache.Version -eq $State.LinesVersion` (cache currently in sync, before this call's bump).
3. Bump `$State.LinesVersion`.
4. If extendable: append the new line's rows (`Get-GenAITuiVisualRowsForLine -Line $line -LineIndex
   ($State.Lines.Count - 1) -Width $contentW`) to `VisCache.Rows`; then if a trim occurs in this call,
   remove from the front of `VisCache.Rows` every row with `LineIndex -lt $trim` and decrement each
   remaining row's `LineIndex` by `$trim` (mirroring `RemoveRange(0,$trim)`); set `VisCache.Version =
   $State.LinesVersion`.
5. If not extendable: leave `VisCache` as-is (now version-stale) - the next read recomputes fully.

The new line's `LineIndex` is computed BEFORE the trim and then decremented in step 4, exactly
mirroring the State.Lines mutation order, so the cache equals a fresh wrap after the call.

The empty-buffer cap-trim, ScrollOffset growth, and selection-line shifting in `Add-GenAITuiLine` are
unchanged.

### Small independent items (render-path CPU)

- `ConvertTo-GenAIStreamLine`: guard the per-chunk work (env/host probes + scriptblock allocations)
  behind `if ($buf.Contains([char]10) -or $Flush) { ... }` so the common no-newline chunk does nothing
  but accumulate. Behavior unchanged (the emit/flush logic only ever ran when a newline or flush was
  present).
- `Get-GenAIGradientText`: memoize the STATIC (non-animated, `Phase < 0`) result keyed on
  `"$Text|$($From -join ',')|$($To -join ',')"`; never cache the animated path. Behavior unchanged.
- `Get-GenAIInlineSegment`: hoist the alternation regex to a file-load `$script:` compiled
  `[regex]` instance (used per rendered line). `Get-GenAILineColor`'s literal bold `-match` stays a
  native `-match` (benchmarked faster than a cached `.IsMatch` per the audit).
- `Format-GenAITuiHeaderPanel`: replace the per-row `ForEach-Object` render closure with a `foreach`
  into a `[StringBuilder]` (mirrors `Format-GenAISegmentRow`). Behavior unchanged.

## Data flow

Keystroke: event -> `Update-GenAITuiState` (no Add -> version stable) -> `Get-GenAITuiFrame` ->
`Get-GenAITuiVisualLines` cache hit. Drag: `SelectExtend` `$getVis` hit + render hit (both reuse the
cache; no Add). Streaming: each `Add-GenAITuiLine` extends `VisCache` incrementally; each subsequent
`Get-GenAITuiFrame` hits. Resize / sidebar toggle: `contentW` changes -> width mismatch -> one full
recompute at the new width, then hits resume.

## Error handling / risk

The sole risk is cache-vs-truth divergence (would render stale/wrong rows). Mitigations: the shared
per-line helper makes incremental == full by construction; any uncertainty (missing cache, width
change, version skew) falls back to a full recompute; cached rows are read-only. No new exceptions are
introduced; `Get-GenAITuiVisualLines` is pure given State. `Invoke-GenAITuiRender` is untouched.

## Performance

- Keystroke / drag / scroll in a large buffer: O(buffer) re-wrap -> O(1) cache hit (render still
  O(viewport) for the visible slice).
- Streaming below the 5000 cap: O(N^2) -> O(N) (incremental append).
- Streaming at the cap: ~O(N)/line (trim pass), comparable to today, never worse.
- Small items: per-chunk / per-line / per-frame constant-factor CPU savings on real paths.

## Governance / deploy (IL5)

All edits are `Private/` TUI brain + one new private helper + tests. Pure PowerShell, no binaries,
ships to IL5. No model calls, no execution, no console-write changes. Independent of the held
classic-removal branch; deployable on its own as a responsiveness improvement (it does NOT fix the AV
bug - see the audit and the open TUI-render-bug memory).

## Testing

The cache is fully unit-testable via the pure functions (no real console). Decisive equivalence tests:
- **Per-line helper:** `ConvertTo-GenAITuiVisualLine` output is unchanged vs. the pre-refactor function
  (existing `Private.TuiVisualLines.Tests.ps1` / `Private.TuiVisualHelpers.Tests.ps1` stay green; add a
  direct helper test for a multi-row line and a segmented line).
- **Read-cache:** a second `Get-GenAITuiVisualLines` with no buffer change returns the cached rows
  (same reference / equal content); a width change recomputes; a fresh state computes.
- **Incremental append equivalence:** starting empty, `Add-GenAITuiLine` N lines one at a time; after
  each, assert `VisCache.Rows` equals `@(ConvertTo-GenAITuiVisualLine -Lines $State.Lines -Width $w)`
  (covers single-row, multi-row > width, empty, and segmented lines).
- **Trim equivalence:** append past 5000 lines; assert `VisCache.Rows` equals a fresh wrap (front rows
  dropped, `LineIndex` decremented correctly).
- **Width-change invalidation:** append at width W1, then read at W2; assert equals a fresh wrap at W2.
- **Frame integration:** `Get-GenAITuiFrame` produces identical `Rows`/`CursorCol` with the cache as a
  fresh-state frame would (the existing frame tests guard this; add a streamed-then-rendered case).
- **Small items:** `ConvertTo-GenAIStreamLine` (existing suite green; no-newline chunk emits nothing),
  `Get-GenAIGradientText` (static result identical + memoized; animated path still varies),
  `Get-GenAIInlineSegment`/`Get-GenAILineColor` (existing colorizer suites green),
  `Format-GenAITuiHeaderPanel` (existing header-panel suite green).
- Full Pester suite + `./build.ps1 -Task Lint` (0 Error-severity). TestDrive/in-memory state only - no
  network, host, or real console.

## Out of scope / future

The O(1) relative-base trim; the `Invoke-GenAITuiLoop` `cmdMeta`/`ctx` reorder; any AV-bug fix (on-box
investigation); further TUI render work.
