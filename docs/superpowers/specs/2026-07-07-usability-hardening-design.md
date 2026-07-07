# Sessions & tasks usability hardening — Design (Packages A + B)

**Date:** 2026-07-07
**Status:** Approved (user: "Run A and B", from the 2026-07-07 usability review). Fable 5 orchestrates;
Opus 4.8 subagents implement. Evidence: `.git/sdd/usability-sessions.md`, `.git/sdd/usability-tasks.md`
(file:line for every finding).

## Context

A two-reviewer usability walk of `/session` and `/task` concluded both mental models are sound; the
friction is in communication, symmetry, and lifecycle guards — plus one data-loss bug and one
governance-adjacent scope bug. Two packages, two branches, shipped independently: **A** (bugs + quick
wins, branch `feature/usability-a`) and **B** (affordances, branch `feature/usability-b`).

## Package A — bugs + quick wins

### A1 — picker "new" collision no longer overwrites (BUG, data loss)
`Start-GenAIChat.ps1:119-123`'s picker "new" branch creates a session without the duplicate check
`/session new` has (`Set-GenAISession.ps1:60`), so a name that collides by safe-name silently
overwrites the existing `session.json` (conversation lost). **Fix:** if a session with that safe-name
already exists, LOAD it instead of creating — message: `Session '<name>' already exists - resuming it.`
No data is ever overwritten from the picker.

### A2 — `/session rm` confirms
`/session rm <name>` gains a `Read-GenAIPrompt` y/N confirm (`Delete session '<name>' and its
conversation? (y/N)`), matching `/task rm`'s existing confirm and `/checkpoint rm`'s mechanism.
Declining prints a cancel notice. (Sessions' only lossy verb; today it deletes instantly.)

### A3 — terminal tasks are guarded (view-only made real)
The single-active design said switching to a `done`/`abandoned` task "only selects it for viewing" —
but nothing enforces it: `run`/`run all`/`plan`/`pause`/`verify run` on a terminal task drive or
revive it. **Fix:** those subcommands check the selected task's Status first and refuse with
`Task '<name>' is <status> - /task resume to reopen it, or /task new.` (`resume` keeps its existing
force-reactivate role — that IS the reopen affordance.) `switch` to a terminal task appends
`(view-only - /task resume to reopen)` to its confirmation.

### A4 — switching communicates what changed
- `/session switch` (and the picker's resume path message if it shares the code) appends the settings
  it applied: ` - model <m>, provider <p>` (role appended when set). The user is never silently moved
  to a different model again.
- Task activation (`/task new`/`switch`-to-non-terminal/`resume`) prints `(auto-paused '<other>')`
  when `Suspend-GenAIOtherActiveTask` paused something (surface what today is audit-only).

### A5 — `/task run <n>` wording
Usage/help/CBH text clarifies `<n>` is a step COUNT (`run up to <n> steps`), not a step index. No
behavior change.

### A6 — small seams
- `/session switch` warns when the target `WorkingDir` no longer exists (`working dir is missing;
  !//run///apply will fail there`) — switch still proceeds (the dir may be a detached drive).
- The three disagreeing `/session` verb lists (`Set-GenAISession.ps1:212` registration, `:35` list
  footer, `:113` usage) unify to one canonical set (incl. `panel`).
- **Verify confirm becomes per-task** (`Set-GenAITask.ps1:524-529`): `$script:genAIVerifyConfirmed`
  (one typed `run` authorizes ALL tasks for the session) becomes a session-scoped SET of task names —
  gate 3 is confirmed per task. Strictly tighter than today; governance-positive.

## Package B — affordances

### B1 — `/session show` + richer list
`/session show [name]` (bare = active): Name, WorkingDir (+missing marker), Model, Provider, Role,
Pinned, Created, LastUsed, message count. `/session list` rows gain `model` and a relative last-used
(the picker already computes one) so a switch can be previewed. Registration/usage strings updated.

### B2 — `/task edit` + `/task step`
- `/task edit goal <text>` / `/task edit verify <command>` (bare `/task edit` = usage) mutate the
  active task's fields, audited (`edit-goal`/`edit-verify`). Editing the verify command REVOKES that
  task's per-task typed-run confirm (from A6) — the human re-confirms the changed command. The verify
  command remains 100% human-typed (governance unchanged); `VerifyEnabled` is untouched.
- `/task step add <desc>` (append, pending) / `step rm <n>` (y/N confirm) / `step skip <n>` /
  `step done <n>` / `step reset <n>` (failed|skipped|done -> pending, the retry lever) — `<n>` 1-based
  per the display convention, mapped to the stored 0-based Index; renumbering on rm keeps Index dense.
  All audited (`step-added`/`step-removed`/`step-edited`). Pure store CRUD — no execution.
- Terminal-task guard (A3) applies to `edit`/`step` too.

### B3 — startup task-resume nudge
At startup, after the session-resume message: if any non-terminal task exists, print
`Task '<name>' (<done>/<total> done, <status>) - /task resume to continue.` for the most recently
used one. NO auto-activation — activation stays an explicit `/task resume` (single-active semantics
untouched). Read-only.

### B4 — hotkey discoverability
The `/help` header line gains ` Ctrl+S sessions   Ctrl+T tasks` so the sidebars are learnable in-app.

## Non-goals

No new top-level commands (all additions are subcommands — the README/help coverage guards see only
command names, so they stay green; README rows for `/session`/`/task` are updated per the
keep-README-current rule). No step reordering. No task templates. No change to gates' ORDER or the
apply pipeline. No auto-activation of tasks at startup.

## Testing

Every change lands with Pester coverage in the existing dispatch-test style (`InModuleScope`, mocked
`Write-GenAIOutput`/`Read-GenAIPrompt`, temp `-Root` registries): the picker collision path (load not
overwrite), rm confirm/decline, each terminal-status guard, the switch settings-delta and auto-pause
strings, per-task verify confirm (task A confirmed ≠ task B), `/session show` output, every
`/task edit`//`step` verb incl. renumbering + 1-based mapping + audit events, and the startup nudge
formatter. Full suite + lint 0 Error-severity per package.

## Governance (IL5)

Registry CRUD + presentation only. No execution added anywhere; the verify command stays human-typed;
gate 3 becomes STRICTER (per-task); terminal-task guards REDUCE what can run. Ships with posture
improved, not just unchanged.
