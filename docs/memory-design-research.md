# Research: wiki/markdown-style memory for PowerGenAI

*2026-07-24 — design research, no implementation yet.*

## The ask

Give PowerGenAI a durable, human-readable memory: facts the assistant retains across
sessions, stored as markdown ("wiki-style"), recalled into context when relevant — the
missing layer between hand-authored `POWERGENAI.md` standing instructions and the
per-session conversation history.

## Where the ecosystem landed (2025–2026)

File-based markdown memory went from folk practice to the dominant pattern:

- **Claude Code auto-memory** is the reference implementation: a per-project `memory/`
  directory of one-fact-per-file markdown with frontmatter, plus a `MEMORY.md` index
  (capped ~200 lines / 25KB) that is the only thing loaded into context at session
  start. The model writes new files and index lines as it learns; everything is plain
  markdown the user can read, edit, or delete. Recall of a topic file's full body
  happens on demand, surfaced as a "Recalled memory" notice.
- **Karpathy's `llm-wiki.md`** (April 2026) frames the same idea as a copy-pasteable
  *pattern*, not a library: a self-organizing wiki of interlinked markdown pages the
  agent maintains for the user's domain.
- The research taxonomy converged on **episodic / semantic / procedural** tiers;
  practical tools (e.g. Spring AI's AutoMemoryTools) simplify to "curated typed facts
  that survive forever" vs "chat history for the current task".
- The **counter-position** (mem0 et al.): flat files don't scale past a few hundred
  facts without real retrieval (embeddings, graphs). Valid — but their fix assumes a
  vector store and network services, which IL5 rules out. At personal-tool scale
  (tens to low hundreds of facts) lexical retrieval over good frontmatter is enough,
  and is exactly what Claude Code ships.

## Constraints peculiar to PowerGenAI

These narrow the design space considerably, mostly in a good way:

1. **No tool/function calling in the chat loop.** Claude Code's model *pulls* memory
   with file tools mid-turn. PowerGenAI's model gets one chat completion — recall must
   be **pushed**: whatever memory is relevant gets injected into the standing prompt
   before the turn. An index-always + relevance-expanded design fits; a "model browses
   its memory" design does not.
2. **The model can't write files either — and shouldn't.** House governance: model
   output is never executed and file writes are human-gated (`/apply`, `/buildfeature`).
   Memory writes are writes. So: explicit user writes (`/remember`) are ungated;
   AI-*proposed* memories go through a y/N confirm per item, audit-logged, exactly like
   the existing pipelines.
3. **IL5 = no embeddings, no vector DB, no SQLite dependency.** Retrieval must be
   lexical (keyword/trigger scoring over frontmatter) — pure PowerShell, no new deps.
4. **Deploy boundary.** The memory *code* ships in `Public\`/`Private\`; the memory
   *data* lives under `%APPDATA%\PowerGenAI\` like Sessions/Tasks/Roles — nothing new
   crosses the IL5 deploy subset.
5. **Existing machinery to reuse:** `ConvertFrom-GenAISkillFile` (frontmatter+body
   parser), `Get-GenAISystemPrompt` (standing-prompt composition point),
   `Test-GenAIJsonModeSupport` + JSON-envelope generation (structured extraction),
   the confirm-gate + append-only audit pattern, `ConvertTo-GenAISessionSafeName`
   (scope naming), and optionally the pure-PS git engine (versioned memory dir).

## Options

### A. Single rolling `MEMORY.md` per scope, injected whole

`/remember` appends a bullet; the file rides into the standing prompt like a second
`POWERGENAI.md`.

- Pros: trivial to build; zero new concepts; fully human-readable.
- Cons: no structure, no relevance filtering — token cost grows linearly forever;
  no wiki character; curation is manual file editing; degrades exactly the way the
  anti-file critique predicts.

### B. Index + one-fact-per-file topic store, push-recall by lexical triggers  ← recommended

`%APPDATA%\PowerGenAI\Memory\global\` + `Memory\<workspace-safe-name>\` (keyed off the
session working directory, mirroring the Sessions registry). Each memory is a small
markdown file: frontmatter (`name`, `description`, `type: user|project|feedback|reference`,
`triggers:` keywords, timestamps) + fact body + optional `[[wikilinks]]` to related
memories. A generated `MEMORY.md` index (one line per fact, hard cap) is injected via
`Get-GenAISystemPrompt` every turn; before each turn a lexical scorer matches the last
user message(s) against `triggers`/`description`/names and injects the top-K full
bodies under a `Recalled memory:` header, with a dim TUI notice naming what was
recalled. `[[links]]` from a recalled note pull one hop of "see also" names into the
index view.

- Pros: the proven industry pattern; fits push-only recall; bounded token cost
  (index cap + top-K); wiki-linked and fully human-editable; reuses the skill parser,
  safe-name, gate, and audit machinery; scope model matches sessions; testable pure
  (parser/scorer/renderer are IO-free).
- Cons: more moving parts than A; lexical recall misses paraphrases (mitigate with
  `triggers:` curation and `/recall <name>` manual pull); index injection costs tokens
  every turn (mitigate: cap + `/memory off` + env var).

### C. Full knowledge base (basic-memory-style entities/relations + search index, pull via `/recall`)

Wiki pages with typed relations, an inverted-index JSON for search, graph traversal.

- Pros: strongest long-horizon recall; the truest "wiki".
- Cons: over-engineered for a chat client at personal scale; index maintenance and
  relation extraction want model help that then wants gating; significant new pure-PS
  surface to test; most of the benefit over B arrives only at a corpus size this tool
  may never reach. B upgrades into C later without breaking the store format.

## Write paths (for B)

1. **Explicit (phase 1, no AI):** `/remember <fact>` writes a file + index line
   (prompting briefly for name/type or deriving them); `#`-prefix lines and `/context`
   gain an optional "promote to memory" step so today's ephemeral spellings feed the
   durable store. `/memory list|show|rm|search` for curation.
2. **Assisted (phase 3, gated):** at `/compact`, on `/memory distill`, or at session
   close, the fast model (`GENAI_FAST_MODEL`) extracts candidate memories from the
   conversation as a JSON envelope (update-vs-new against the existing index to avoid
   duplicates); each candidate shown for y/N; accepted ones written + audit-logged
   (`Logs\memory-audit.jsonl`). The model proposes; the human ratifies — same shape as
   `/buildfeature`.

## Suggested phasing

1. **Store + surface:** file format, parser (generalize the skill parser), scope
   resolution, `/remember`, `/memory` CRUD, index generation, injection via
   `Get-GenAISystemPrompt` (third part, own char budget alongside the 16K
   `POWERGENAI.md` cap). Pure and Pester-friendly.
2. **Relevance recall:** trigger/keyword scorer, top-K body injection, `Recalled:`
   TUI notice, `/recall <name>` manual pull, `[[wikilink]]` resolution.
3. **Gated distillation:** fast-model extraction + confirm + audit.
4. **Garnish (optional):** git-init the memory dir with the pure-PS git engine for
   history/undo; global-vs-workspace promotion; staleness nudges (LastUsed touch on
   recall, prune hints in `/memory list`).

## Open questions for the maintainer

- Scope default: workspace-first with explicit `--global`, or global-first? (Sessions
  suggest workspace-first.)
- Should recalled bodies count against `/context`'s meter display so the cost is visible?
- Taxonomy: the 4-type `user/project/feedback/reference` set (Claude Code's) vs the
  academic episodic/semantic/procedural? The former is more actionable in prompts.
- Is auto-distillation wanted at all on IL5, or should that phase stay dev-side?

## Sources

- Claude Code memory docs — https://code.claude.com/docs/en/memory
- Auto-memory mechanics write-ups — https://readysolutions.ai/blog/2026-05-29-claude-code-auto-memory-how-it-works/ , https://claudefa.st/blog/guide/mechanics/auto-memory
- Karpathy llm-wiki pattern (survey) — https://github.com/akitaonrails/ai-memory/blob/main/docs/research-karpathy-llm-wiki.md
- Spring AI AutoMemoryTools — https://spring.io/blog/2026/04/07/spring-ai-agentic-patterns-6-memory-tools/
- Memory taxonomy survey — https://zylos.ai/research/2026-04-05-ai-agent-memory-architectures-persistent-knowledge/
- The scale counter-argument — https://mem0.ai/blog/your-ai-agents-memory-is-just-a-file-thats-the-problem
- Filesystem/markdown memory family catalogue — https://www.memoryatlas.dev/families/filesystem-markdown
- Dual-process cognitive memory (research) — https://arxiv.org/pdf/2606.09483
