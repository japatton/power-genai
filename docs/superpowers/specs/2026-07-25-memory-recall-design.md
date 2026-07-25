# Relevance recall for the memory store — Design

**Date:** 2026-07-25
**Status:** Approved (decisions locked with the maintainer). Next: implementation plan (writing-plans).
**Parent feature:** wiki-style markdown memory — see `docs/superpowers/specs/2026-07-25-memory-store-design.md`.
This is **Sub-project B of four**. A (store + surface) shipped 2026-07-25. C (gated distillation) and
D (git history, staleness) remain.

## Problem

Sub-project A injects an **index** of every remembered fact — names, types, and one-line descriptions —
into the standing prompt on every turn. The model therefore knows a fact *exists* but never sees its
**body**. It has to ask, and the user has to answer, which defeats the point of having recorded the
fact in the first place.

## Goals

- Inject the **full bodies** of the few facts relevant to the current turn, chosen by a deterministic
  lexical scorer.
- Keep the always-on index, so a scorer miss degrades to "the model knows the fact exists" rather
  than "the fact is invisible".
- Make every injection **visible** — the user must be able to see which facts were added to a turn.
- Give the user an override (`/recall <name>`) for when the scorer misses.
- Bound the added per-turn cost with a hard cap.
- Decision logic **pure and unit-tested**; no AI call anywhere in this sub-project.

## Non-goals

- **Embeddings, vector search, semantic similarity.** IL5 forbids the dependencies; retrieval stays
  lexical. This is the same constraint that shaped A.
- **Stemming or lemmatization.** "test" will not match "testing". Adding a stemmer is its own work
  and its failure modes are hard to explain to a user.
- **Multi-turn topical memory.** Scoring reads the most recent exchange only (see Decision 3), not a
  sliding window.
- **CJK-quality tokenization.** See "Known limitations".

## Decision 0 (inherited, and still the shaping constraint)

PowerGenAI's chat loop has **no tool calling**, so the model cannot fetch a fact mid-turn. Recall is
**pushed** into the standing prompt before the turn is sent. Every design choice below follows from
that: the scorer must decide *without* the model's help, and it must be cheap enough to run per turn.

## Decisions (locked with the maintainer, 2026-07-25)

1. **The index stays always-on; recalled bodies are added on top.** Rejected alternatives were
   shrinking the index when bodies are injected, and dropping the index entirely. Rationale: with the
   index present, a scorer miss is recoverable — the model can see the fact exists and ask for it. With
   the index gone, every miss is silent and unrecoverable, and lexical scoring *will* miss paraphrases.
   Accepted cost: the standing prompt can reach ~30000 chars (~7500 tokens), which is exactly why
   Sub-project A made that cost visible in `/context`.
2. **Weighted multi-field scoring with a threshold**, not triggers-only and not always-inject-top-K.
   Triggers-only was rejected because a fact with no triggers could never be recalled; always-inject
   was rejected because on an unrelated turn it injects the K least-irrelevant facts and the model may
   treat an injected fact as pertinent.
3. **The scorer reads the last user message *and* the last assistant reply**, with the assistant's
   words weighted at **half**. Reading both means a short follow-up ("and the lint?") still has
   context. The halving is the mitigation for the real risk of scoring the assistant's own output:
   without it, a fact the model mentioned once could keep re-recalling itself.
4. **`/remember` auto-derives triggers** from the fact text at write time. Without this the
   heaviest-weighted field is empty on every new fact and recall quality would be far thinner than the
   scoring design implies, since users are unlikely to hand-edit. Derivation is deterministic
   (stopword removal), **not** an AI call. Hand-editing still overrides.

## Architecture

### Per-turn data flow

```
last user message + last assistant reply
        |  Get-GenAIMemoryTokenSet        (shared tokenizer)
        v
   @{ User = <tokens>; Assistant = <tokens> }
        |  Get-GenAIMemoryScore           (per cached fact)
        v
   scored facts
        |  Select-GenAIRecalledMemory     (threshold, top-K, char cap, one wikilink hop)
        v
   chosen facts
        |  Format-GenAIRecalledMemory
        v
   injected block  ->  Get-GenAISystemPrompt, part 3 of 4
```

### Components

| Unit | Kind | Contract |
|---|---|---|
| `Get-GenAIMemoryTokenSet` | pure | text -> deduped lowercase content-word array (stopwords dropped) |
| `Get-GenAIMemoryScore` | pure | one record + token sets -> `[int]` score |
| `Select-GenAIRecalledMemory` | pure | records + token sets + K/threshold/cap -> chosen records, score order |
| `Format-GenAIRecalledMemory` | pure | chosen records -> the injected block string (`''` when none) |
| `Get-GenAIMemoryTriggerWord` | pure | fact text -> capped trigger list for `/remember` |
| `Get-GenAISystemPrompt` | wiring | gains optional `-TurnText`; adds recall as part 3 |
| `Invoke-GenAIRecall` (`/recall`) | command | one-shot force-include a named fact next turn |

**One tokenizer, used on both sides.** `Get-GenAIMemoryTokenSet` tokenizes both the turn *and* (via
`Get-GenAIMemoryTriggerWord`) the fact text at write time. If those two diverged, an auto-derived
trigger could be unmatchable by construction — a silent, near-undebuggable failure.

### Scoring

```
score = SUM over matched distinct words of ( fieldWeight * sourceWeight )

fieldWeight:   triggers 3 | name + description 2 | body 1
sourceWeight:  last user message 2 | last assistant reply 1
```

Defaults: **K = 3**, **threshold = 6** (a fact qualifies when `score >= 6`), **cap = 6000 chars**.

Threshold 6 has a plain-English meaning: *one trigger word in the user's own message is enough
(3 x 2); a word appearing only in the assistant's previous reply counts half.* All three values are
constants in one place and are expected to be revised after real use — the spec fixes the *shape*, not
the tuning.

Three rules that must be explicit, because each is otherwise readable two ways:

- **A word scores once, at its highest-weighted field.** A word appearing in both `triggers` and
  `body` scores 3, not 4. Otherwise a fact that merely repeats its own trigger words in its body would
  outrank a more relevant one, and the score would reward verbosity.
- **A word appearing in both the user message and the assistant reply takes the user weight (2), not
  the sum.** Same reasoning: no double counting.
- **Ties break by name, ascending.** The injected prompt must be reproducible for the same inputs;
  an unstable order would make the model's behavior irreproducible turn to turn for no reason.

### Wikilink expansion

A recalled fact's body may contain `[[other-name]]`. One hop is followed, and the linked fact
contributes its **index line only** (name + description), never its body. This keeps "see also"
cheap; expanding bodies transitively would multiply the per-turn cost for diminishing relevance.

- Hop lines **count against the 6000-char cap**, and are added **after** all chosen bodies — so a
  "see also" line can never displace an actual recalled body.
- A link to a fact **already recalled in full is skipped**, not repeated as a hop line.
- A link naming a fact that does not exist is **silently ignored** — dangling `[[links]]` are expected
  in a hand-editable wiki and must not surface as an error in the prompt.
- The hop is followed from recalled bodies only, and **never recursed** (a hop line's own links are not
  followed).

### Budgets

| Standing-prompt part | Cap | Enforced by |
|---|---|---|
| `POWERGENAI.md` project context | 16000 chars | `Import-GenAIProjectContext` (existing) |
| Memory index | 8000 chars | `Format-GenAIMemoryIndex` (A) |
| **Recalled bodies** | **6000 chars** | **`Select-GenAIRecalledMemory` (B)** |
| Active role | uncapped (author-controlled) | — |

Ordering is **project context -> memory index -> recalled bodies -> role**, so the persona's
instructions remain the last thing the model reads.

### Both turn consumers must pass turn text

There are **two** call sites for the standing prompt on the turn path:
`Private/Invoke-GenAIChatTurn.ps1` (http providers) and `Private/Invoke-GenAIClaudeTurn.ps1` (the
claude CLI shell-out). **Both** must pass `-TurnText`, or recall silently works on one provider and
not the other. This mirrors a known hazard in this codebase — the streaming-interrupt work had to be
read differently at these same two consumers. A test must cover both.

`Public/Set-GenAIContext.ps1` (`/context`) is the third caller. It passes the last exchange so its
`standing:` figure reflects a realistic turn instead of understating by omitting recall.

### Visibility

When anything is injected, the loop prints a dim one-line `Recalled: <names>` notice
(`Write-GenAIOutput`, role `notice-dim`). This is not cosmetic: injected content influences the reply,
so the user must be able to attribute it. It is the read-time counterpart to Sub-project A's `source`
column.

### `/recall <name>`

Forces a named fact's body into the **next** turn regardless of score, using `/attach`'s one-shot
semantics (consumed by the next turn; retained if that turn fails). It is the escape hatch for a
scorer miss, and the reason lexical scoring's imprecision is acceptable rather than fatal.

## Testing

Pester 5, `InModuleScope PowerGenAI`, no network and no real host. Every scoring/selection/format unit
is pure and table-driven. Specific cases that must be covered:

- A turn matching nothing injects nothing (empty string, no notice).
- One trigger word in the user's message alone clears the threshold; the same word appearing only in
  the assistant's reply does not.
- The char cap drops the lowest-scoring body rather than truncating one mid-fact.
- The wikilink hop contributes an index line, not a body, and does not recurse.
- Ties are broken deterministically, so the injected prompt is reproducible.
- Both turn consumers pass `-TurnText`.
- Auto-derived triggers from `/remember` are matchable by the scorer (the shared-tokenizer property).

## Known limitations (documented, not solved)

- **The stopword list is English**, and tokenization splits on non-letter/digit boundaries, so CJK text
  yields one giant token and recall is weak for non-Latin facts — even though Sub-project A made
  *storing* them work. Fixing it means n-gram tokenization, which is separate work.
- **No stemming**: "test" does not match "testing". Deliberate; a stemmer's misfires are hard to
  explain and it is not needed to prove the design.
- **Lexical scoring misses paraphrases.** Mitigated by the always-on index (Decision 1) and `/recall`.

## Deploy boundary

Code ships (`Public\`, `Private\`); memory data continues to live under the app-data root. `docs/` is
dev-only. Nothing new crosses the IL5 deploy subset, and this sub-project adds no execution capability
and no AI call.
