# Memory history and staleness (Sub-project D) — Design

**Date:** 2026-07-27
**Status:** Approved (decisions locked with the maintainer). Next: implementation plan (writing-plans).
**Parent feature:** wiki-style markdown memory — `docs/superpowers/specs/2026-07-25-memory-store-design.md`.
This is **Sub-project D of four**, the last. A (store + surface) and B (relevance recall) shipped
2026-07-25; C (gated distillation) shipped 2026-07-27.

## Problem

Two gaps, both created or sharpened by the sub-projects before this one.

**A memory change is unrecoverable.** The store is plain files with no history. Sub-project C added a
*model-driven* writer, and the review effort that went into its human-fact guard — three independent
checks and a final adversarial gate — was expensive precisely because a bad write could not be undone.
The residual risks C accepted (a `distilled` claimant in a differently-named file; two same-named
candidates in one batch) are tolerable only because they cannot touch a `human` fact. With history,
that whole class degrades from permanent to reversible.

**The store only grows.** Nothing records which facts still earn their place in the standing prompt.
A stale fact is not merely clutter: the index is capped at 8000 chars and recalled bodies at 6000, so
dead facts crowd out live ones.

## Goals

- Every content change to the memory store is committed, automatically, with a message saying what
  happened and why.
- `/memory undo` reverses the last change, including a creation.
- `/memory history` shows what changed recently.
- `/memory list` shows how old each fact is and when it was last recalled, and flags likely-dead ones.
- No new dependency, no external binary, nothing that fails on an IL5 box.

## Non-goals

- **Versioning recall statistics.** See Decision 1 — this is the decision the whole design turns on.
- **`/memory restore <sha>`.** See Decision 4.
- **Automatic pruning.** Staleness produces a *hint*; deletion stays a human act via `/memory rm`.
  A feature that silently deletes the user's notes to save prompt budget is not one worth shipping.
- **Syncing the memory repo anywhere.** No remotes, no push. Local history only.
- **Rewriting C's accepted residuals.** History makes them recoverable; it does not re-open them.

## Verified before designing

Measured against the existing pure-PowerShell git engine, not assumed:

- **It works on macOS.** `Initialize-GenAIGitRepo` → `Add-GenAIGitFile` → `New-GenAIGitCommit` →
  `Get-GenAIGitLog` round-trips, and produces `refs/heads` as proper nested directories despite the
  `'refs\heads'` literal in the source.
- **Real git can read what it writes.** `git log --oneline` lists the commit, `git status` is clean,
  `git fsck` reports nothing. So the user can inspect or recover with real git if they have it, while
  PowerGenAI itself needs no git binary.
- **It is fast enough.** 190 ms to commit a 60-file store from scratch; **50 ms** for an incremental
  one-file commit. Acceptable on `/remember`, which is human-initiated.
- **`Restore-GenAIGitTree` does NOT prune.** Restoring an older tree rewrites tracked content but
  **leaves files added since in place**. Undoing a creation therefore requires an explicit delete
  step (Decision 5). Discovered by probe; this would otherwise have surfaced as "undo silently does
  nothing" for the most common case.
- **The index is authoritative after a restore.** `Read-GenAIGitIndex` returns exactly the restored
  tree's entries, giving the prune step a reliable target list.

## Decisions (locked with the maintainer, 2026-07-27)

1. **Recall never touches a memory file.** The research note said "LastUsed touch on recall"; taken
   literally that is a trap. Recall runs on **every turn**, so touching files would mean a commit per
   turn — thousands of meaningless commits burying the real ones, plus file writes on the warm path
   that Sub-project B deliberately kept cheap. Recall statistics therefore live in
   `Memory/.recall-stats.json`, which is **never staged**. Git history then contains only genuine
   content changes, which is exactly what makes `/memory undo` meaningful.
2. **Commits are automatic, not manual.** The one time history is needed is the time nobody
   remembered to run a manual command. Rejected: a `/memory commit` verb.
3. **One commit per mutation, not per operation.** A distillation run accepting three facts produces
   three commits. Finer-grained undo, and no operation-boundary plumbing threaded through the
   distiller. Accepted cost: a chattier log.
4. **`/memory undo` reverts the last change only.** No `restore <sha>`. It matches the actual failure
   ("that just clobbered something"), and `Restore-GenAIGitTree` makes it small. Recovering something
   older means repeated undos, or real git. Rejected: a general restore verb, whose blast radius is
   the entire store.
5. **Undo prunes.** After restoring the parent tree, any `*.md` under the memory root not present in
   the restored index is deleted. Without this, undoing a creation leaves the file on disk *and* in
   the store listing — undo would appear to do nothing in its most common case.
6. **On by default,** with `POWERGENAI_NO_MEMORY_GIT` to disable — mirroring `POWERGENAI_NO_DISTILL`.
   Pure PowerShell, no binary, and the repo is interoperable, so the cost of being wrong is a few KB
   of objects in the app-data dir.
7. **Stale = never recalled AND not updated in 90 days.** Both conditions must hold, so a
   rarely-needed but occasionally-used fact is never flagged. A named constant, expected to be tuned
   after real use.

## Architecture

### Units

| Unit | Kind | Contract |
|---|---|---|
| `Initialize-GenAIMemoryRepo` | IO | idempotent init at the memory root + write `.gitignore`; never throws |
| `Save-GenAIMemoryHistoryPoint` | IO | stage path(s), commit with a structured message; never throws |
| `Get-GenAIMemoryHistory` | IO | `Get-GenAIGitLog` → display records (sha, when, message) |
| `Restore-GenAIMemoryPrevious` | IO | undo: restore parent tree, **prune**, commit, refresh the cache |
| `Get-GenAIMemoryRecallStat` / `Update-GenAIMemoryRecallStat` | IO | the un-versioned sidecar |
| `Format-GenAIMemoryStaleness` | pure | age + last-recalled + stale marker for `/memory list` |

### Where the repo lives

One repo at the memory root (`<root>/Memory`), covering `global/` and `workspaces/<safe>/` in a single
history. The user thinks of "my memory" as one thing; one history matches that, and a per-scope repo
would fragment an undo that spans a scope move.

`.gitignore` at the root excludes `.recall-stats.json`. Staging is explicit-path anyway, so the ignore
file is belt-and-braces for a user running real `git add -A`.

### Commit points

Three mutation sites, all routed through the single `Save-GenAIMemoryHistoryPoint` chokepoint —
following the lesson from Sub-project C, where guard and write reasoning about different values was
the root cause of three separate defects:

| Site | Trigger |
|---|---|
| `Private/Save-GenAIMemory.ps1` | every write (`/remember`, distillation, promote/demote) |
| `Public/Set-GenAIMemory.ps1` — `rm` | deletion |
| `Public/Set-GenAIMemory.ps1` — promote/demote | the delete half of a scope move |

Message format — greppable, and it records provenance because that is the governance-relevant
distinction C established:

```
remember: pester-pin (workspace, human)
distill: build-constraint (global, distilled)
rm: stale-note (workspace, human)
promote: api-key-policy (workspace -> global)
undo: revert 4f2a1c9 (distill: build-constraint)
```

### Undo algorithm

1. Read the log. Fewer than two commits → report "nothing to undo" and stop.
2. Restore the parent commit's tree (`Restore-GenAIGitTree`).
3. **Prune:** enumerate `*.md` under the memory root; delete any whose repo-relative path is absent
   from `Read-GenAIGitIndex`'s post-restore entries.
4. Stage the affected paths and commit `undo: revert <sha7> (<original subject>)`. Undo is itself a
   commit, so it is undoable.
5. **Re-run `Import-GenAIMemoryStore`.** `CLAUDE.md` requires every cache-invalidation point to do
   this; skipping it leaves the standing prompt serving facts that no longer exist on disk.

Undo is human-confirmed (`y/N`), showing the subject of the commit about to be reverted.

### Staleness

`Memory/.recall-stats.json` maps a fact's `(scope, workspace, name)` to `{ LastRecalled; RecallCount }`.

> **Amended 2026-07-28, during implementation.** This originally said `(scope, name)`. That is not
> sufficient: `Scope` is the two-value enum `global|workspace`, so `workspace:<name>` cannot tell
> `workspaces/A/` from `workspaces/B/` and two workspaces would still share one counter — exactly
> half of the defect this section exists to prevent. The key is therefore `<scope>:<bucket>:<name>`,
> with the bucket read off the record's own `Path` rather than re-derived from a working directory,
> so it tracks the legacy ASCII spelling `Resolve-GenAISafeNamePath` falls back to. A pre-existing
> name-only sidecar is migrated: the formatter reads through to the bare-name key, and the first
> scoped recall adopts that counter and retires the legacy key.

Updated
in memory by `Update-GenAIRecallBlock` as facts are recalled; flushed at session close and before
`/memory list` renders — never on the per-turn path (Decision 1). The stats are advisory, so losing
the last few on a crash is acceptable.

`/memory list` gains an age column and a `stale` marker. When any fact is stale, one hint line points
at `/memory rm`. Nothing is deleted automatically.

### Failure behaviour

`Save-GenAIMemoryHistoryPoint` and the stats writer **never throw** — the same rule as C's audit log,
for the same reason: a broken history must not abort or corrupt a memory write the user asked for.
A failed commit is reported once and the write stands.

If `Test-GenAIGitRepo` reports an unsupported repo (e.g. a sha256 store), history disables itself for
the session with one notice rather than failing every write.

## Testing

Pester 5, `InModuleScope PowerGenAI`, no network. Every test passes `-Root` into `$TestDrive`; **no
test may touch the real memory store** — the same isolation rule the C work was held to, now enforced
suite-wide by `tests/Tests.Hygiene.Tests.ps1`.

Cases that must be covered:

- A write produces exactly one commit, with the name, scope and source in the message.
- **Undo of a creation removes the file** — the prune step, which the engine does not do for us.
- Undo of an edit restores the previous body and preserves the file.
- Undo of a deletion restores the file.
- Undo re-runs `Import-GenAIMemoryStore`, so the standing prompt matches disk.
- Undo with fewer than two commits reports "nothing to undo" and changes nothing.
- Undo is itself committed, so undo-of-undo works.
- A failing commit does not abort the write, and is reported.
- `POWERGENAI_NO_MEMORY_GIT` disables committing while leaving reads and `/memory list` working.
- Recall updates the sidecar and **produces no commit** — the invariant behind Decision 1, and it
  needs a test that fails if recall ever starts touching files.
- `.recall-stats.json` is never staged.
- Staleness requires both conditions: a recalled-but-old fact is not stale; a new never-recalled fact
  is not stale.

## Deploy boundary

Code ships (`Public\`, `Private\`); the repo and the stats file live under the app-data root with the
memory data. `docs/` stays dev-only. No new dependency and **no execution capability** — the git
engine is pure PowerShell and no external binary is invoked.

## Deferred

- `/memory restore <sha>` and any branch/remote support.
- Automatic pruning of stale facts.
- Surfacing history in the TUI beyond `/memory history`.
- Garbage-collecting loose objects; the store is small enough that pack files are unnecessary.
