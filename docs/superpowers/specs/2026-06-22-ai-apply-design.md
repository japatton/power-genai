# AI Apply (/apply) — Design

**Date:** 2026-06-22
**Status:** Approved (brainstorm). Next: implementation plans (writing-plans), built in 2 sub-plans.
**Roadmap position:** Sub-project 4 (final) of the git-managed-sessions effort.
1. Git engine — DONE. 2. Session git cockpit — DONE. 3. Checkpoints — DONE.
4. **This spec — AI drafts code → human approves → apply + commit.**

## Problem

The user can manage a codebase with git from inside PowerGenAI (cockpit) and snapshot/rollback it
(checkpoints), but applying an AI-suggested code change is still manual copy-paste. `/apply` closes the
loop: describe a change, the AI drafts the new file content, you review a diff, and on approval it is
written — behind the full IL5 governance gate (`/buildfeature` is the template) with the checkpoint
system as the safety net. The generated code is **never executed**.

## Goals

- `/apply <instruction>` (instruction may reference existing files via `@path`) → the AI returns a
  multi-file change-set of **full file contents**; on human approval the files are written.
- Reuse the proven governance: static validation, an advisory critique, a diff preview, an explicit
  confirm-before-apply, and an append-only audit log. Never execute generated code.
- Auto-checkpoint before writing (instant rollback via `/checkpoint restore`).
- After applying, offer to commit via the engine.

## Non-goals

- Executing or testing the generated code.
- Surgical patch/diff application (we use full-file content + show the full diff).
- Letting the AI pull arbitrary repo context on its own (context is the repo tree + only the
  `@path`-referenced files — bounded and explicit).
- Auto-applying without confirmation; auto-committing without an offer.

## Decisions (resolved in brainstorm)

1. **Multi-file** change-set (full file content per file).
2. **Full new file content** (not patches).
3. **Checkpoint + apply + offer commit** (auto-checkpoint; write; then `commit now? (y/N/message)`).
4. **PS syntax-gate (block) + advisory AI critique** before confirm.

## Architecture

Two plans. `Private/` helpers (parse/validate/write/audit) + a `Public/` command. Reuses the engine,
checkpoints, `Invoke-GenAIBuildCall`, and `/buildfeature`'s JSON-mode probe.

### Data the AI returns

A JSON change-set: `{ "files": [ { "path": "<repo-relative, forward-slash>", "content": "<entire new
file>" } ] }`. Requested via the cached `response_format`/JSON-mode probe (`Test-GenAIJsonModeSupport`),
with a fenced-JSON fallback parse. `path` is normalized and constrained to the working dir (no `..`
escape, no absolute/rooted paths — rejected).

### Plan A — apply helpers (`Private/`)

- `ConvertFrom-GenAIApplyResponse -Text <string>` → `object[]` of `@{ Path; Content }` — parse the
  model's JSON (strip code fences first); throw a clear error if it is not the expected shape; reject any
  `Path` that is absolute or escapes the working dir (`..`).
- `Test-GenAIApplyPowerShell -Path <string> -Content <string>` → `@{ Ok<bool>; Errors<string[]> }` —
  for `.ps1/.psm1/.psd1`, AST-parse (`[System.Management.Automation.Language.Parser]::ParseInput`) and
  report parse errors; non-PS → `Ok=$true`. Used to gate apply (any failure aborts the whole set).
- `Write-GenAIApplyChangeSet -WorkingDir <dir> -Changes <object[]>` → `string[]` of written paths —
  write each file's content under the working dir (creating dirs), after a final in-function path-safety
  check (defense in depth). Pure file IO; no execution.
- `Add-GenAIApplyAuditRecord -Record <hashtable>` → `$null` — append one JSON line to
  `<ModuleBase>\Logs\apply-audit.jsonl` (dir created lazily); never throws (audit failure must not abort).
  Record fields: `timestampUtc; user; instruction; model; paths; decision; checkpointId`.

### Plan B — the `/apply` command (`Public/`)

- `Public/Invoke-GenAIApply.ps1` — self-registers `/apply` (Action). Orchestrates:
  1. Resolve the active session + `$script:genAISessionWorkingDir`; require an active session.
  2. **Context:** repo tree (paths via the engine's working-file walk, capped) + full content of each
     `@path` token in the instruction (read from the working dir; size-capped per file).
  3. **Generate:** build messages (system: "return ONLY a JSON change-set of full file contents…" +
     user: instruction + context); `Invoke-GenAIBuildCall -Model (Get-GenAIDefaultModel)`; parse via
     `ConvertFrom-GenAIApplyResponse`.
  4. **Critique (advisory):** a fast-model static review of the change-set, printed; never blocks.
  5. **PS gate:** `Test-GenAIApplyPowerShell` each file; if any fails, print errors and abort (no write).
  6. **Diff preview:** per file, `Get-GenAIGitDiffLine` (current content vs new; new file = all adds),
     colorized via the existing diff formatter.
  7. **Confirm:** one `Read-GenAIPrompt` y/N for the whole set; decline → audit `decision=declined`, no write.
  8. **Apply:** `New-GenAICheckpoint` ("before /apply: <instruction>") → `Write-GenAIApplyChangeSet` →
     `Add-GenAIApplyAuditRecord` (decision=applied, checkpointId).
  9. **Offer commit:** `commit now? (y / N / type a message)`; on yes, stage the written files
     (`Add-GenAIGitFile`) and `New-GenAIGitCommit` (typed message, else AI-drafted via the cockpit's
     staged-diff path). If the working dir isn't an engine repo, skip with a note.
  - Whole flow wrapped in try/catch → one clean red line.

## Data flow

`/apply add logging to @util.ps1` → gather (tree + util.ps1 content) → gateway → JSON change-set →
critique → PS gate → per-file diff → confirm → checkpoint → write files → audit → offer commit.

## Error handling

- No active session / empty instruction → message, no-op.
- Malformed model JSON, or a path escaping the working dir → clear error, no write (audit `decision=error`).
- PS parse error in any returned file → abort with the errors, no write.
- Gateway error → caught, reported, no write.
- Decline at confirm → no write; audit `decision=declined`.
- Audit/commit failures are caught and reported but never roll back an already-applied write (the
  checkpoint is the recovery path).

## Governance (IL5)

- **Never executes** generated code — it is only parsed (JSON), AST-checked, diffed, and (on confirm)
  written to disk.
- **Human confirm-before-apply** (single y/N for the whole change-set); **auto-checkpoint** before any
  write; **append-only audit** of every attempt (applied/declined/error); the **PS syntax gate** blocks
  broken PowerShell.
- File content + instruction go only to the approved STARK gateway via the one provider layer
  (`Invoke-GenAIBuildCall`); model id from `Get-GenAIDefaultModel`. No model output is ever piped to
  `/run`/`!`.
- Path safety: returned paths are constrained to the working dir at parse time and again at write time.

## Performance

Context is bounded (tree paths + only `@path`-referenced files, size-capped), so payloads stay modest.
One generate call + one advisory critique call per `/apply`. The auto-checkpoint hashes the working dir
(same cost as `/checkpoint save`) — acceptable for a deliberate apply.

## Testing

- Helpers: `ConvertFrom-GenAIApplyResponse` (valid JSON, fenced JSON, malformed → throw, `..`/absolute
  path → reject); `Test-GenAIApplyPowerShell` (valid PS ok, broken PS → errors, non-PS ok);
  `Write-GenAIApplyChangeSet` (writes files + dirs, path-safety); `Add-GenAIApplyAuditRecord` (appends a
  JSONL line, never throws). On `TestDrive`.
- Command: mock `Invoke-GenAIBuildCall` (return a JSON change-set), `Read-GenAIPrompt`,
  `New-GenAICheckpoint`/`Get-GenAICheckpointPath` (TestDrive), and `Write-GenAIOutput`. Assert: files
  written ONLY on confirm; decline writes nothing; the PS gate blocks a bad `.ps1` (no write); the
  auto-checkpoint precedes the write; the audit record is appended; the commit offer stages+commits on
  yes. **No test executes generated code, hits the network/host, or writes real user data.**

## Deploy boundary (IL5)

All `/apply` code is `Public/` + `Private/` (+ engine/checkpoints) → ships. Tests + docs are dev-only.
The audit log is `<ModuleBase>\Logs\apply-audit.jsonl` (runtime data, like `/buildfeature`'s audit).

## Out of scope / future

Patch/surgical edits, AI-chosen context beyond `@path`, multi-turn iterative apply, running tests on the
result, and applying to non-session directories.
