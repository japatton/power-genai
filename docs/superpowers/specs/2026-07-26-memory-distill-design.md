# Gated AI distillation for the memory store — Design

**Date:** 2026-07-26
**Status:** Approved (decisions locked with the maintainer). Next: implementation plan (writing-plans).
**Parent feature:** wiki-style markdown memory — `docs/superpowers/specs/2026-07-25-memory-store-design.md`.
This is **Sub-project C of four**. A (store + surface) and B (relevance recall) shipped 2026-07-25.
D (git history for the memory dir, staleness nudges) remains.

## Problem

The store only fills when the user types `/remember`. Facts established in conversation — a build
constraint discovered while debugging, a preference stated in passing — are lost unless the user
stops and records them by hand. In practice that means the store stays thin, and a thin store makes
recall (Sub-project B) look useless when the real gap is capture.

## Goals

- Let a **fast model propose** candidate memories from the conversation.
- Write nothing without a **per-item human confirmation**.
- Keep provenance trustworthy: everything this sub-project writes is `source: distilled`, and a
  human-authored fact can never be altered by a model.
- **Audit every decision**, including declines and errors.
- Never make exiting the app slower or failable because distillation exists.

## Non-goals

- **Editing candidates in place.** Rejected during brainstorming: it needs an inline editing
  affordance the TUI input row does not have, and it muddies provenance (a model draft the user
  rewords is neither cleanly `human` nor cleanly `distilled`). The user edits the file afterward.
- **Bulk accept.** There is deliberately no "accept all" — see Decision 3.
- **Updating `human` facts.** See Decision 2.
- **Retrieval changes.** Distilled facts are scored and recalled by B's existing machinery with no
  special treatment beyond being visibly labelled.

## This is the first sub-project that makes an AI call

A and B are entirely deterministic. C introduces both a model call and the ability to write
`source: distilled`, so it is the first place the memory feature carries governance weight. The
shape deliberately mirrors `/buildfeature`, the existing precedent for "the model proposes, the
human ratifies, everything is logged".

The risk that makes it different from `/buildfeature`: a generated feature file is inert until
someone runs it, and a bad `/apply` diff is visible once and then gone. **An accepted memory is
injected into every subsequent prompt.** Its influence is durable, which is why the confirm gate is
per-item and why provenance is enforced in code rather than by convention.

## Decisions (locked with the maintainer, 2026-07-26)

1. **All three trigger points ship:** `/memory distill` (explicit), **immediately before `/compact`
   replaces the history**, and at session close. The maintainer chose this over explicit-only, having
   been shown the rubber-stamping risk at session close.

   **The `/compact` trigger must run *before* compaction, not after.** Compaction's whole job is to
   summarize older turns away; distilling from the post-compaction transcript would extract from
   text that has already lost the detail worth capturing. That ordering is the entire reason this
   trigger is worth having.

   **Mitigations, which are requirements, not niceties:**
   - Every automatic trigger opens with a **single** gate — "Distill N candidate memories? (y/N)" —
     so declining costs one keystroke and never walks the user through a queue.
   - At session close, a declined or failed distillation **discards** candidates rather than queuing
     them; a stale review queue invites exactly the inattentive approval the gate exists to prevent.
   - **Exit is never blocked.** A model error, a slow call, or a missing fast model logs and exits.
2. **A model may never touch a `source: human` fact.** A candidate matching one is discarded as a
   duplicate and never offered. The model may only propose a **new** fact or an **update to a fact
   already marked `distilled`**. Rejected alternatives: updating a human fact while keeping the
   `human` label (the label would be a lie), and updating it with a flip to `distilled` (accepting a
   wording tweak would silently reclassify something the user wrote, irreversibly until D adds git).
3. **Per-item `y/N`, with no bulk-accept affordance.** One candidate at a time, showing name, type,
   scope and full body. Rejected: a numbered list with `all`, because `all` is the likeliest keystroke
   at session close and would turn the gate into a formality.
4. **The model's proposed `source` is ignored.** `distilled` is written unconditionally by the store
   layer, never read from the model's envelope, so a model cannot label its own output `human`.
5. **`POWERGENAI_NO_DISTILL` disables the two automatic triggers only.** `/memory distill` keeps
   working. This is not a feature kill switch — the maintainer chose to ship distillation enabled on
   IL5 — it is an escape for a user who wants distillation on demand without a prompt at every
   compact and exit.

## Architecture

### Units

| Unit | Kind | Contract |
|---|---|---|
| `ConvertTo-GenAIDistillPrompt` | pure | recent messages + existing index -> the extraction prompt |
| `ConvertFrom-GenAIDistillResponse` | pure | model text -> validated candidate records (or an error) |
| `Resolve-GenAIDistillTarget` | pure | candidate + existing facts + write-path occupant -> `new` \| `update` \| `discard` |
| `Resolve-GenAIMemoryFilePath` | IO (probe only) | `(name, scope)` -> the one file path a write lands on |
| `Get-GenAIMemoryOccupant` | IO | that path -> the fact already there, or `$null` |
| `Invoke-GenAIMemoryDistill` | orchestrator | model call, per-item confirm, write, audit |
| `Add-GenAIMemoryAuditRecord` | IO | append one JSONL line; never throws |
| wiring | — | `/memory distill`, pre-compaction offer in `/compact`, session-close offer |

### What the model sees

The **last 20 messages**, passed through the existing `Protect-GenAISensitiveText` so credentials in
the transcript are redacted before the extraction call. The bound keeps the call cheap and bounded;
redaction matters because this is a *new* call whose content also lands in a prompt the user did not
compose. The existing memory **index** is included so the model can avoid re-proposing known facts —
a cheap first-pass dedupe on top of the authoritative one below.

### Candidate shape and validation

The model returns a JSON envelope of candidates, each with `name`, `description`, `type`, `body`, and
optional `triggers`. Validation is strict and happens in `ConvertFrom-GenAIDistillResponse`:

- `type` must be one of `user|project|feedback|reference`; anything else rejects that candidate.
- `name` is re-derived through the same safe-name path `/remember` uses, so a model cannot choose a
  path-hostile or degenerate name.
- Any `source` field present in the envelope is **discarded**, not read (Decision 4).
- **At most 5 candidates** are taken per run. This cap is what makes per-item confirmation tolerable
  and bounds the damage of a model that returns a hundred.
- A malformed envelope yields zero candidates and an audited `error` — never a partial write.

### Dedupe: reuse B's scorer, not name matching

`Resolve-GenAIDistillTarget` scores every existing fact against the candidate's text using
Sub-project B's `Get-GenAIMemoryScore` and `Get-GenAIMemoryTokenSet`. The highest scorer above a
threshold is the match target:

- match is `source: human` -> **`discard`** (Decision 2)
- match is `source: distilled` -> **`update`** that fact
- no match above threshold -> **`new`**

Name matching was rejected: a duplicate phrased differently derives a different name and would slip
through as a new fact, which is precisely the case dedupe exists to catch.

**But the score check cannot be the only check, because the write is by name.** `Save-GenAIMemory`
overwrites whatever file the candidate's `(name, scope)` resolves to, so a *sub-threshold* candidate —
one the scorer calls a different fact — still destroys whatever already occupies that file. A second,
scope-qualified check therefore follows the score check: `Resolve-GenAIMemoryFilePath` resolves the
file (the same call the write makes), `Get-GenAIMemoryOccupant` reads it, and the occupant is handed
to `Resolve-GenAIDistillTarget` as **data** so the resolver stays pure. Occupied by a `human` fact ->
`discard`; by a `distilled` fact -> `update`, so the user sees the `replaces:` line.

Comparing names *in memory* — stored or sanitized — cannot do this job, and two attempts at it both
failed the same way. The write path is **not a pure function of the name**:
`Resolve-GenAISafeNamePath` falls back to the pre-Unicode ASCII spelling when only that file exists on
disk, so a candidate named with an accent resolves onto `caf-notes.md`. That fallback is
filesystem-dependent and invisible to any in-memory comparison, which is how a guard reporting `new`
came to sit in front of a write that replaced a `human` fact — the exact failure Decision 2 forbids.
The rule the implementation now holds to is: **the file the guard inspects is the file the write lands
on, because one function computes both.** The gate is one-way — it may tighten a disposition, never
loosen one — and a `human` score match discards before the gate is even consulted.

**A third check, discard-only, covers what the occupant check structurally cannot see.** The occupant
check inspects *one file*; it says nothing about a `human` fact whose frontmatter `name:` sanitizes to
the write name while living in a *differently named file* (`name: coffee-preference` inside
`notes-a.md` — the store is documented as hand-editable). Accepting such a candidate overwrites
nothing, so it is not a governance breach, but it leaves **two facts under one name**, one `human` and
one `distilled`, both in `/memory list` and both in the standing prompt index where the model sees one
name with two meanings. So an in-memory scan over the records already passed in runs last, and its
**only** possible outcome is `discard`: never a write, never an `update`, never a change to the
resolved coordinates. That keeps the one-shared-value rule intact — the coordinates still come only
from the shared path function — and it is not full parity with `/remember`'s version of the same
scan, but an asymmetric trade. It is **stronger** on the shared human-fact check: sanitized,
case-insensitive name matching (catching `Coffee Preference` vs `coffee-preference`, which
`/remember`'s raw stored-name comparison does not) and an unconditional discard rather than only when
the body differs. It is deliberately **weaker** for a `distilled` claimant living in another file,
because the same unconditional skip of `distilled` records that protects a legitimate update also lets
a non-occupant/non-target distilled claimant through unchallenged — a known non-governance residual (no
`human` fact can reach it, since a human claimant vetoes even a distilled-occupant update). **The
less-trusted writer's human-fact protection must not be weaker than the human-typed one's** — which is
what this check fixes — even though its guards overall are not a strict superset of `/remember`'s.

**The threshold is a named constant starting at 12** — deliberately higher than B's recall threshold
of 6. The two thresholds answer different questions: recall asks "is this fact worth showing?", where
a false positive costs some prompt tokens, while dedupe asks "is this the same fact?", where a false
positive **silently discards a real candidate** (if it wrongly matches a `human` fact) or **overwrites
the wrong memory**. The costlier error deserves the stricter bar. Like B's constants, this is expected
to be tuned after real use; the spec fixes the reasoning, not the number.

**Update semantics.** An accepted `update` rewrites `description`, `body`, and `triggers`, **preserves
the original `created`**, refreshes `updated`, and keeps `source: distilled`. The confirm prompt for an
update shows the **existing body alongside the proposed one**, because "replace this text with that
text" is not a decision the user can make from the new text alone.

### Scope and type

`type` comes from the model (validated); **scope comes from A's existing `Resolve-GenAIMemoryScope`**
type-driven rule (`user`/`feedback` -> global, `project`/`reference` -> workspace). Distillation
introduces no new scope logic.

### Audit

`Logs\memory-audit.jsonl`, following `Add-GenAIApplyAuditRecord`'s shape and its two hard rules:
JSONL append, and **never throw** — a failed audit must not abort or corrupt the operation.

Each record carries `timestampUtc`, `user`, `model`, `trigger` (`distill|compact|close`), `name`,
`type`, `scope`, `disposition` (`new|update|discard`), `decision`
(`accepted|declined|discarded|error`), and the candidate's one-line `description`.

**`discarded` is a decision, and it is not `declined`** (amended 2026-07-27, approved by the
maintainer). A candidate that duplicates a `human` fact is dropped before the user is ever asked —
Decision 2 — and originally nothing was written to the log at all. That made an empty run and an
all-human-duplicates run indistinguishable, which means **the never-touch-a-human-fact invariant could
not be audited**: there was no way to answer "has this feature ever actually refused to overwrite
something I wrote?" from the log. That is the single most governance-relevant event distillation can
produce, and it was the one event it did not record.

Reusing `declined` was rejected. "The machine refused on the human's behalf" and "the human said no"
are different facts about a run, and collapsing them would destroy exactly the distinction the record
exists to make — an auditor reading `declined` could no longer tell whether the gate worked or the
user simply said no. A `discarded` record carries the same fields as the others, plus a `detail`
naming the fact it duplicated and which check ruled (score match or write-path collision), so the log
answers "which of my facts did this protect?".

Both discard routes are logged — the score match and the write-path collision. Candidates the
**parser** rejected (invalid `type`, empty body, degenerate name) are deliberately **not** logged:
they never reached a disposition, so they are parse noise rather than governance events, and counting
them would inflate the one number an auditor is meant to trust.

**The full body is deliberately not logged.** An accepted body already exists in its memory file;
logging declined or discarded bodies would copy rejected model text into a second location for no
operational benefit. The description preserves enough to answer "what did it propose and what did I
decide". This rule applies to `discarded` exactly as it does to `declined`.

### Failure behaviour

| Condition | Behaviour |
|---|---|
| No fast model configured | Report it, audit `error`, write nothing |
| Provider cannot do the call | Report it, audit `error`, write nothing |
| Malformed / unparseable envelope | Zero candidates, audit `error`, write nothing |
| Zero candidates found | Say so plainly; no gate, no audit noise |
| Any failure at session close | Log and **exit anyway** (Decision 1) |

## Testing

Pester 5, `InModuleScope PowerGenAI`, no network — the model call is mocked at
`Invoke-GenAIBuildCall`, mirroring how `/buildfeature`'s tests work. No writes outside `$TestDrive`;
every store call passes `-Root`.

The five governance invariants each need a test that would fail if the invariant were removed:

1. An envelope claiming `source: human` still writes `distilled`.
2. A candidate matching a `human` fact is discarded and never presented.
3. Declining writes nothing; accepting writes exactly one file.
4. Declines, discards and errors all produce audit records, and a discard is recorded as `discarded`
   rather than `declined` (both discard routes, and never carrying the candidate's body).
5. A throwing model call at session close does not prevent exit.

Plus: the 5-candidate cap holds against an over-long envelope, and `POWERGENAI_NO_DISTILL` suppresses
the automatic triggers while leaving `/memory distill` working.

## Deploy boundary

Code ships (`Public\`, `Private\`); memory data and `Logs\` stay per-user. `docs/` is dev-only.
Distillation adds an AI call but **no execution capability** — nothing generated is ever run.

## Deferred

- Editing a candidate before accepting (see Non-goals).
- Distilling from a session's *stored* history rather than the live conversation.
- Any automatic write path. There will always be a human keystroke between a model's proposal and a
  file on disk.
