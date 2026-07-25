# Wiki-style markdown memory — Design

**Date:** 2026-07-25
**Status:** Approved (decisions locked with the maintainer). Next: implementation plan for Sub-project A.
**Research:** `docs/memory-design-research.md` (2026-07-24) — ecosystem survey, options A/B/C, sources.
**Parent feature:** durable, human-readable memory for PowerGenAI, decomposed into
**A** (store + surface, this spec's first plan), **B** (relevance recall), **C** (gated distillation),
**D** (garnish: git history, staleness). Option **B** from the research is the chosen architecture.

## Problem

PowerGenAI has hand-authored standing instructions (`POWERGENAI.md`) and per-session conversation
history (Sessions), but nothing in between: no way for a fact learned in one session to be retained,
curated, and recalled in a later one. Everything durable must be typed by hand into a monolithic file;
everything learned in conversation dies with the session.

## Goals

- A **memory** = one small markdown file: frontmatter (`name`, `description`, `type`, `triggers`,
  `source`, timestamps) + a fact body + optional `[[wikilinks]]`.
- **Two scopes** — global (facts about the user and how to work) and per-workspace (facts about a
  project) — keyed off the active session's working directory, mirroring the Sessions registry.
- A generated **index** injected into the standing system prompt every turn, under a hard char cap.
- **Push-based recall** (Sub-project B): a lexical scorer selects top-K full bodies to inject.
- Human-readable and human-editable at every step: plain markdown, no database, no index format the
  user can't read.
- Decision logic **pure and unit-tested**; IO tested via `$TestDrive` and `-Root` params.

## Non-goals

- **Embeddings / vector search / SQLite.** IL5 forbids the dependencies; retrieval is lexical.
- **Model-driven memory browsing.** PowerGenAI's chat loop has no tool calling — see Decision 0.
- **Replacing `POWERGENAI.md`** (hand-authored project instructions) or **Sessions** (conversation
  history). Memory is the third, distinct layer.
- **Episodic transcript storage** — that is what Sessions already are.

## Decision 0 (the architectural constraint)

**Recall must be pushed, not pulled.** Claude Code's memory works because its model calls file tools
mid-turn to fetch what it needs. PowerGenAI gets exactly one chat completion per turn through the
provider choke point, with no tool calling. Therefore whatever memory is relevant must be composed
into the standing prompt *before* the turn. This eliminates any "the model browses its memory" design
and is why an index-always + relevance-expanded store (research Option B) is the only fit.

## Decisions (locked with the maintainer, 2026-07-25)

1. **Scope default is type-driven.** `type: user` and `type: feedback` default to **global**;
   `type: project` and `type: reference` default to **workspace**. Explicit `--global` / `--workspace`
   overrides always win. Rationale: facts about the human should follow them between projects; facts
   about a repo should not leak into unrelated ones. `/memory promote` moves a memory between scopes
   (in Sub-project A, not deferred) so a wrong default is cheap to correct.
2. **Memory is counted in `/context`, as its own line.** `Get-GenAIContextMeter` today counts only
   conversation messages against the 12000-token history-trim budget — it is blind to the entire
   standing prompt, so a full 16000-char `POWERGENAI.md` is invisible. The meter gains a **separate
   standing-prompt line** (project context + role + memory index + recalled bodies) rather than
   folding those tokens into the history number, because the 12000 budget is specifically about
   history trimming and standing context is never trimmed. Fixes a pre-existing honesty gap.
3. **Taxonomy is the 4-type set:** `user` | `project` | `feedback` | `reference`. Chosen over
   episodic/semantic/procedural because the types must *change behavior* to be worth having — here
   they drive the scope default (Decision 1) and remain legible when hand-editing files. `episodic`
   would also overlap Sessions.
4. **Auto-distillation (Sub-project C) ships enabled on IL5**, gated by a per-item `y/N` confirm and
   an append-only audit log — the same model-proposes / human-ratifies shape as `/buildfeature`.
   *Not* flag-dark like `/task verify`.
5. **Provenance is mandatory from day one.** Every memory file carries `source: human | distilled`.
   Because Decision 4 ships distillation hot, and because a bad memory differs from a bad `/apply`
   diff — it is injected into *every subsequent prompt* rather than being a one-shot artifact —
   provenance must be recorded at write time and visible at read time. `/memory list` shows the
   source; the `Recalled:` notice (Sub-project B) names exactly what was injected. Retrofitting
   provenance later is impossible: existing files would be indistinguishable.
6. **The store is cached in memory, not re-read per turn.** Index injection is on the per-turn hot
   path, and the perf audit (`docs/perf-review-2026-06-22.md`) flags per-turn rework as a recurring
   cost. The store parses once into `$script:GenAIMemory` at module load — exactly the
   `Import-GenAISkill` → `$script:GenAISkills` idiom — and is invalidated on write and by `/reload`.

## Architecture

### Store layout

```
%APPDATA%\PowerGenAI\Memory\
  global\<safe-name>.md
  workspaces\<workspace-safe-name>\<safe-name>.md
```

The base resolves through `Get-GenAIAppDataRoot` (cross-platform: `%APPDATA%` on Windows,
`~/.config` elsewhere). Workspace dirs are named with `ConvertTo-GenAISessionSafeName` over the
active session's `WorkingDir`. The `workspaces\` interlevel exists so a workspace can never collide
with `global\`.

### File format

```markdown
---
name: pester-5-pinned
description: The test suite requires Pester 5, not 6
type: project
triggers: pester, test, bootstrap
source: human
created: 2026-07-25T10:30:00
updated: 2026-07-25T10:30:00
---

`build.ps1 -Task Bootstrap` installs the newest Pester (6.x); the suite is Pester 5
and fails discovery on 6. Pin with `-MaximumVersion 5.99`.

See also [[winci-windows-runner]].
```

### Injection

`Get-GenAISystemPrompt` today joins two parts (project context, role). It gains a **third part**: the
memory index, rendered by `Format-GenAIMemoryIndex` from the cached store. Budgets, each enforced at
its own source (the `Import-GenAIProjectContext` 16000-char cap is the precedent):

| Part | Cap | Enforced by |
|---|---|---|
| `POWERGENAI.md` project context | 16000 chars | `Import-GenAIProjectContext` (existing) |
| Active role | uncapped (author-controlled) | — |
| Memory index | 8000 chars | `Format-GenAIMemoryIndex` (A) |
| Recalled bodies | 6000 chars | recall composer (B) |

Total standing prompt is therefore bounded at roughly 30000 chars (~7500 tokens) — a real cost
against the 12000-token history budget, which is precisely why Decision 2 makes it visible.

### Sub-projects

- **A — store + surface** *(first plan)*: path/scope resolution, file parser + renderer, store IO,
  index rendering, `$script:GenAIMemory` cache, `Get-GenAISystemPrompt` third part, `/remember`,
  `/memory list|show|rm|search|promote`, `/context` standing-prompt line. Working software: facts
  can be recorded, curated, and are present in every prompt.
- **B — relevance recall**: lexical scorer over `triggers`/`description`/`name`, top-K body
  injection, `Recalled:` TUI notice, `/recall <name>` manual pull, one-hop `[[wikilink]]` expansion.
- **C — gated distillation**: fast-model (`GENAI_FAST_MODEL`) JSON-envelope extraction at `/compact`
  / `/memory distill` / session close, update-vs-new dedupe against the index, per-item `y/N`,
  `Logs\memory-audit.jsonl`, `source: distilled`.
- **D — garnish**: git-init the memory dir via the pure-PS git engine for history/undo; staleness
  nudges (touch on recall, prune hints in `/memory list`).

## Testing

Pester 5, `InModuleScope PowerGenAI`, no network and no real host. Pure units (parser, renderer,
scope resolver, index formatter, scorer) are table-driven. IO units take `-Root` and use `$TestDrive`,
mirroring `Get-GenAISessionPath -Root`. New guard: `tests/Docs.ReadmeCoverage.Tests.ps1` already fails
CI for an unregistered command, so `/remember` and `/memory` need README entries in the same change.

## Deploy boundary

Memory **code** ships (`Public\`, `Private\`); memory **data** lives under the app-data root beside
Sessions/Tasks/Themes. Nothing new crosses the IL5 deploy subset. `docs/` (this spec) is dev-only.

## Deferred / revisit

- Recall precision beyond lexical matching (paraphrase misses) — mitigated by curated `triggers:`
  and `/recall <name>`; revisit only if the store outgrows lexical scoring.
- `/memory off` and an env opt-out for the index injection — add in B alongside recall, when the
  per-turn cost becomes user-visible.
