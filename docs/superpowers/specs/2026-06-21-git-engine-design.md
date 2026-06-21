# Pure-PowerShell Git Engine — Design

**Date:** 2026-06-21
**Status:** Approved (brainstorm). Next: implementation plan (writing-plans), Phase 1 first.
**Roadmap position:** Sub-project 1 of a larger effort to make PowerGenAI sessions git-managed:
1. **This spec — the git engine** (plumbing + full core porcelain, pure PowerShell).
2. Session git cockpit (wire the engine to the session `WorkingDir`; status in header; `/git`-style surface).
3. Checkpoints (snapshot conversation + workspace via the engine).
4. AI drafts → human approves → apply + commit (gated, audited).

## Problem

PowerGenAI sessions bind a working directory (a codebase the user grows over time), but the module
is git-blind. The user wants to manage that codebase with git from inside the REPL — both for
hand-authored changes and (later) for AI-drafted changes. The IL5 deployment target **cannot be
assumed to have `git.exe`**, and the deploy boundary ships **only `.ps1`** (no binaries, and a managed
DLL is still a binary). Therefore git capability must be implemented in pure PowerShell + the .NET
base class library, producing a real, git-compatible on-disk repository.

This spec covers **only the engine**: a self-contained, UI-less set of `Private/` functions. No slash
commands, no header, no session wiring — those are later sub-projects that consume this engine.

## Goals

- A pure-PowerShell, **git-on-disk-compatible** engine using only the .NET BCL (no external binary).
- **Full core porcelain:** `init`, `add` (stage), `commit`, `status`, `log`, `diff`,
  `checkout`/restore, `branch`.
- **Read existing real-git repositories**, including **packfiles** (delta-compressed), `packed-refs`,
  and an existing real index.
- **Write** only loose objects + standard refs + a standard index (real git consumes these natively).
- Format-correct enough that real git can read what we write, and we can read what real git wrote
  (verified by cross-validation against `git.exe` on dev machines).
- Every unit small, focused, explicitly parameterized (no ambient cwd), and unit-testable.

## Non-goals

- **Writing packfiles** (we only ever read them; we write loose objects). No `gc`/`repack`.
- **Network / remotes** (no `push`/`pull`/`clone`/`fetch`). "Remote later" is enabled by writing a
  standard on-disk format, but no protocol code now.
- **SHA-256 object-format repos** (SHA-1 only; SHA-256 repos → explicit "unsupported" error).
- **`.gitattributes` filters / CRLF translation** (bytes stored as-is; `core.autocrlf=false` behavior).
- **Rename/copy detection** in diff.
- **Merge, rebase, cherry-pick, stash, tags-as-commands, submodules, worktrees, hooks, reflog.**
- Any UI, slash command, or session integration (later sub-projects).

## Architecture

All components are `Private/` functions, prefix `GenAIGit`, each taking the repo/working directory
explicitly. Pure where possible; I/O confined to the store/refs/index/worktree functions.

### Format decisions (all standard git)

- **SHA-1** object ids only.
- **Object framing:** `"<type> <size>\0<payload>"`, zlib-compressed for loose storage.
- **Read** supports: loose objects, packfiles (`.pack` + `.idx` v2; ofs-delta + ref-delta),
  `packed-refs`, index DIRC **v2 and v3**.
- **Write** produces: loose objects, `refs/heads/*`, `HEAD`, index DIRC **v2**.
- .NET primitives: `System.Security.Cryptography.SHA1`, `System.IO.Compression.ZLibStream`, file I/O.

### Component map

**Object layer**
- `Object codec` — serialize/parse blob·tree·commit·tag; the `"<type> <size>\0<body>"` framing;
  compute the SHA-1 id from the framed bytes.
- `Loose store` — read/write `.git/objects/ab/cdef…` via `ZLibStream`; write is idempotent
  (skip if the object file already exists).
- `Packfile reader` — parse `.idx` v2 (magic `\377tOc`, 256-entry fanout, sorted SHA table, CRC and
  offset tables, 8-byte large-offset table) and `.pack` (varint type+size headers; commit/tree/blob/
  tag + ofs-delta/ref-delta; zlib bodies). Resolve deltas to a base and apply copy/insert
  instructions, recursively. **Read-only.**
- `Object resolver` — `Resolve-GenAIGitId` (full or abbreviated id → full id) and
  `Get-GenAIGitObject` (id → `@{ Type; Size; Bytes }`), searching loose first, then each pack.

**Refs layer**
- `Get-GenAIGitRef`/`Set-GenAIGitRef` — read/write `refs/heads/*`, `refs/tags/*`, and `HEAD`
  (symbolic `ref: refs/heads/<name>` or detached id); read `packed-refs` as a fallback for missing
  loose refs. Write produces loose refs only.

**Index layer**
- `Read-GenAIGitIndex` — parse DIRC v2/v3 (header, sorted entries with ctime/mtime/dev/ino/mode/uid/
  gid/size/20-byte sha/16-bit flags/NUL-padded path, trailing SHA-1 checksum). On a v4 index → clear
  "unsupported index version" error.
- `Write-GenAIGitIndex` — emit DIRC v2 with a correct trailing checksum; dev/ino/uid/gid = 0 on
  Windows.

**Working-tree layer**
- `.gitignore` matcher — parse per-directory ignore files (negation `!`, `/`-anchoring, `*`/`**`/`?`
  globs, dir-only trailing `/`) and decide whether a relative path is ignored.
- `Working-tree scan` — enumerate files (skipping `.git`), classify each against the index and HEAD
  tree: unstaged (working vs index, mtime/size fast-path then hash), staged (index vs HEAD tree),
  untracked (working − index − ignored).

**Diff**
- Myers O(ND) line diff between two byte blobs (or working file vs blob) → unified diff with hunk
  headers (`@@ -a,b +c,d @@`). Binary detection (NUL byte) → "Binary files differ". No rename
  detection.

**Porcelain** (compose the above)
- `Initialize-GenAIGitRepo` — create `.git/` scaffold (`objects/`, `refs/heads/`, `HEAD` → default
  branch, minimal `config`).
- `Add-GenAIGitFile` — hash working file(s) into loose blobs and stage them in the index (honoring
  `.gitignore` for globs).
- `New-GenAIGitCommit` — build a tree from the index, write the commit object (author/committer/
  message/parent from current HEAD), advance the branch ref.
- `Get-GenAIGitStatus` — structured staged/unstaged/untracked lists + current branch.
- `Get-GenAIGitLog` — walk commits from HEAD (or a ref) → ordered records `@{ Id; Author; Date;
  Message; Parents }`.
- `Get-GenAIGitDiff` — diff working tree vs index, index vs HEAD, or two commits/trees.
- `Restore-GenAIGitTree` — checkout a commit/branch into the working tree + index, or restore a single
  path from index/HEAD.
- `Get-/New-/Remove-GenAIGitBranch` — list/create/delete `refs/heads/*`.

**Probe**
- `Test-GenAIGitRepo` — is `<dir>` a repo, and is it a *supported* one (SHA-1, index ≤ v3)? Returns a
  structured verdict so later layers degrade gracefully rather than throwing in the UI.

### API conventions

- Every function takes `-RepoPath` (the dir containing `.git`) and/or `-WorkingDir` explicitly. No
  reliance on `Get-Location`. (This also fixes the latent bug where today's `/commit-msg` git context
  runs in the host cwd instead of the session dir — relevant to the next sub-project, not changed here.)
- Return structured objects (`pscustomobject`/hashtable), not formatted strings — formatting belongs to
  the future cockpit layer.
- Throw with clear messages on corruption/missing objects/unsupported formats.

## Build phasing (one spec, two sequential plans)

Phase 1 and Phase 2 are not independent (Phase 2 builds on Phase 1), so this is one spec with two
plans built in order. Each plan yields working, tested software.

- **Phase 1 — read foundation:** object codec, loose store, packfile reader, object resolver, refs
  (incl. packed-refs), `Get-GenAIGitObject`, `Get-GenAIGitLog`, `Test-GenAIGitRepo`. Deliverable:
  the engine can read any supported real repo (including this project, with packfiles) and walk its
  history.
- **Phase 2 — worktree + write:** index read/write, `.gitignore` matcher, working-tree scan, diff,
  and the mutating porcelain (`init`, `add`, `commit`, `status`, `diff`, `checkout`/restore, `branch`).
  Deliverable: full core porcelain on engine-created and existing repos.

## Data flow (representative)

- **Read a commit:** `Resolve-GenAIGitId` → `Get-GenAIGitObject` (loose? else packfile reader +
  delta-resolve) → object codec parses the commit → record.
- **Commit working changes:** `Add-GenAIGitFile` (blob → loose store, stage in index) →
  `New-GenAIGitCommit` (index → tree objects → commit object → `Set-GenAIGitRef` advances the branch).
- **Status:** `Read-GenAIGitIndex` + HEAD tree + working-tree scan (+ `.gitignore`) → staged/unstaged/
  untracked.

## Error handling

- Missing/corrupt objects, malformed packfiles/idx, bad index checksums → throw with a precise message
  naming the artifact.
- SHA-256 repos, index v4, or other unsupported variants → explicit "unsupported" errors via the codec/
  index reader and surfaced by `Test-GenAIGitRepo`.
- Write operations are idempotent where natural (loose-object write skips existing ids).

## Testing

- **Pester 5**, `InModuleScope PowerGenAI`. Two tiers:
  1. **Format unit tests (always run, no git, no network):** hand-built object bytes with golden
     SHA-1 ids; round-trip write→read of blob/tree/commit; `.idx`/`.pack`/index parsing against small
     committed binary fixtures (incl. a delta object); `.gitignore` match cases; Myers diff cases;
     `Test-GenAIGitRepo` verdicts. Use `TestDrive` for on-disk repos.
  2. **Cross-validation against real git (dev/CI only; auto-skipped when `git.exe` is absent):** a repo
     the engine writes is validated by real `git fsck`/`git log`; reading a real-git repo (with
     packfiles) matches `git log`/`status`/`diff` output. These tests detect `git` and `Set-ItResult
     -Skipped` when missing, so the IL5/no-git environment stays green.
- Cross-validation is the correctness backstop for format fidelity; the format unit tests guard the
  parsers deterministically.

## Deploy boundary (IL5)

- The engine is `Private/*.ps1` only → ships. `tests/` and `docs/` are dev-only.
- No external binary, no DLL, no `git.exe` dependency at runtime. .NET BCL only.
- No Public functions or slash commands in this sub-project.

## Out of scope / future (later sub-projects or beyond)

- Session cockpit (`/git` surface, header status), checkpoints, AI-apply flow.
- Packfile writing / `gc`, remotes/network, SHA-256, merges/rebase/stash/tags/submodules, `.gitattributes`
  filters, rename detection.
