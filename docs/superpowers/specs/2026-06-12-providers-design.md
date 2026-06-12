# Multi-Provider Backends Design (STARK default + Ollama, OpenWebUI, Claude CLI)

**Date:** 2026-06-12
**Status:** Approved (user mandate, decided autonomously per overnight directive)
**Goal:** PowerGenAI gains switchable AI backends so the tool can be exercised against real models
away from IL5: Ollama (local), OpenWebUI (self-hosted), and the Claude Code CLI (shell-out) —
with the DoD STARK gateway remaining the byte-identical DEFAULT.

## User mandate + autonomous decisions

The user directed: "See if we can also take advantage of OpenWebUI, Ollama, Cloud models
leveraging the Claude CLI... This will also help perform actual tests away from IL5." Decisions
made autonomously (user asleep), grounded in web research (verified against current docs) and a
LIVE probe of the local Claude CLI (v2.1.172):

- **OpenAI-compatible HTTP providers ride the existing path.** Ollama and OpenWebUI both speak
  the OpenAI chat/completions dialect (verified: both emit `data: [DONE]`, both tolerate
  temperature/max_tokens, Ollama honours stream_options.include_usage natively, OpenWebUI
  passes it upstream). The single-gateway architecture generalizes to a PROVIDER REGISTRY:
  `Invoke-GenAIRestCall`/`Invoke-GenAIStreamCall` resolve base URL + endpoint paths + auth from
  the active provider instead of constants. STARK stays the default with identical behavior.
- **Claude CLI is a process-kind provider**, not HTTP. Probed facts that drive the design:
  `claude -p --output-format json` returns `{result; session_id; is_error; total_cost_usd;
  usage}`; prompts pipe via STDIN (quoting-safe, no arg-length limit); session threading via
  `--resume <session_id>` is dramatically cheaper than transcript replay (cache reads); the
  pure-chat safety set is `--tools "" --disallowedTools "mcp__*" --safe-mode` (--safe-mode is
  REQUIRED to keep the developer machine's CLAUDE.md SessionStart hook out of backend calls;
  --bare would break OAuth auth). v1 is BUFFERED (no token streaming for this provider;
  stream-json is a documented future option).
- **Golden rule 2 evolves** (user-directed change): "one gateway path" becomes "one PROVIDER
  layer" — every AI call goes through the provider-resolved `Invoke-GenAIRestCall`/
  `Invoke-GenAIStreamCall`/`Invoke-GenAIClaudeTurn`; no endpoint constants outside the registry;
  STARK remains the default and the only provider on the IL5 deploy boundary's happy path.

## Constraints

- STARK default: with no provider configured, every request, header, and test behaves
  byte-identically to today. The IL5 deploy boundary is unchanged (providers ship as code but
  default off; no new dependencies).
- IL5 invariants: /buildfeature gates untouched; /run + ! human-typed only; no generated-code
  execution. Buildfeature continues to work on ANY http provider (it goes through
  Invoke-GenAIRestCall); on the claude provider, /buildfeature is BLOCKED with a notice
  (its JSON-envelope + critique flow assumes the HTTP body contract; out of scope to port).
- Tests never hit the network or spawn the real CLI: HTTP providers tested by asserting the
  URL/headers Invoke-RestMethod receives (mock); the CLI provider tested by mocking the
  process wrapper.

## Design

### 1. Provider registry — `Get-GenAIProviderRegistry` + `$script:genAIProvider`

New Private `Get-GenAIProviderRegistry` returns the static table:

| Name | Kind | BaseUrl (default) | ChatPath | ModelsPath | Auth |
|---|---|---|---|---|---|
| `stark` | http | `https://api.genai.mil/v1` | `/chat/completions` | `/models` | current env key, header unchanged |
| `ollama` | http | `http://localhost:11434` (env `POWERGENAI_OLLAMA_URL` overrides) | `/v1/chat/completions` | `/v1/models` | `Bearer ollama` (value ignored by Ollama but required) |
| `openwebui` | http | env `POWERGENAI_OPENWEBUI_URL` (REQUIRED, no default) | `/api/chat/completions` | `/api/models` | `Bearer` from env `POWERGENAI_OPENWEBUI_KEY` (REQUIRED) |
| `claude` | cli | n/a | n/a | n/a | the logged-in Claude CLI |

`$script:genAIProvider` holds the ACTIVE provider hashtable (resolved entry + live BaseUrl/Key);
initialized to `stark` at module load and by `Start-GenAIChat`; `POWERGENAI_PROVIDER` env var
sets the startup provider (invalid/missing-config values fall back to stark with a warning).
New Private `Resolve-GenAIProvider -Name` validates + materializes an entry (checks required
env for openwebui; checks `Get-Command claude` for claude) and returns it or throws with a
actionable message.

### 2. HTTP path generalization (STARK byte-identical)

`Invoke-GenAIRestCall` and `Invoke-GenAIStreamCall` currently build the URI and auth header
from constants. Both change to resolve from `$script:genAIProvider` (defaulting to the stark
entry when the variable is unset — import-order safe):
- URI = `BaseUrl` + (endpoint mapped per provider: the callers keep passing the logical
  endpoint `chat/completions` or `models`; the provider maps it to its ChatPath/ModelsPath).
- Auth header = provider-resolved. STARK's existing key/env behavior is preserved verbatim.
- Everything else (body serialization, SSE parsing, error handling) is provider-agnostic —
  research confirmed both new HTTP providers emit OpenAI-shape SSE with `[DONE]`.

### 3. Claude CLI provider

- New Private `Invoke-GenAIClaudeCliProcess -ArgumentList <string[]> -StdinText <string>`:
  the THIN process wrapper (Start-Process/& claude with stdin piping) — the single mock point.
- New Private `Invoke-GenAIClaudeTurn -UserInput -SystemPrompt` implementing the turn:
  - Session-threaded: `$script:genAIClaudeSessionId` (null = first turn). First turn args:
    `-p --output-format json --tools "" --disallowedTools "mcp__*" --safe-mode` (+
    `--model <m>` when the active model maps: passthrough when it matches `^(sonnet|opus|haiku|fable|claude-)`).
    Subsequent turns add `--resume <sessionId>`.
  - Prompt via STDIN. On the first turn the prompt includes the flattened prior history
    (role-tagged transcript) so a mid-session provider switch carries context; on resumed
    turns only the new user input is sent.
  - Parse JSON: `is_error` true OR exit code != 0 -> error (specific handling: a failed
    `--resume` resets the session id and retries ONCE with flattened history).
  - Success: stores `session_id`, maps `usage` (input_tokens/output_tokens ->
    prompt_tokens/completion_tokens/total_tokens) into `$script:genAILastUsage`, returns the
    `result` text.
- `Invoke-GenAIChatTurn` routes: when `$script:genAIProvider.Kind -eq 'cli'`, skip the
  streaming path entirely and call `Invoke-GenAIClaudeTurn` (emitting its reply through the
  same OnLine per-line colorizer path as the buffered branch); history-commit semantics
  unchanged (commit only on success).
- `/clear` and provider switches reset `$script:genAIClaudeSessionId`.

### 4. `/provider` command + UI

- New Public `Set-GenAIProvider` registered as `/provider`: no arg lists providers with the
  active one marked and each one's readiness (env present? claude on PATH?); with arg,
  resolves + switches, resets per-provider session state (`genAIJsonModeSupported` probe
  cache, claude session id), and prints the active model hint.
- `/models` works per provider (http: provider models path; claude: prints the static alias
  list sonnet/opus/haiku + note that full ids pass through).
- Header line 2 shows the provider when not stark: `Model: ollama:llama3.2:3b` style prefix
  via `Update-GenAITuiHeader` (`stark` shows no prefix — today's look preserved).
- `/buildfeature` on the claude provider: immediate notice "switch to an http provider" and
  abort before any prompt (one guard at the top of New-GenAIFeature).

### 5. Components

| File | Change |
|---|---|
| `Private/Get-GenAIProviderRegistry.ps1` | NEW — static registry + Resolve-GenAIProvider |
| `Private/Invoke-GenAIRestCall.ps1` | MOD — provider-resolved URI + auth (stark default identical) |
| `Private/Invoke-GenAIStreamCall.ps1` | MOD — same resolution |
| `Private/Invoke-GenAIClaudeCliProcess.ps1` | NEW — thin process wrapper (mock point) |
| `Private/Invoke-GenAIClaudeTurn.ps1` | NEW — session-threaded CLI turn |
| `Private/Invoke-GenAIChatTurn.ps1` | MOD — cli-kind routing |
| `Private/Update-GenAITuiHeader.ps1` | MOD — provider prefix on Model when not stark |
| `Public/Set-GenAIProvider.ps1` | NEW — /provider |
| `Public/Get-GenAIModels.ps1` | MOD — per-provider models path / claude static list |
| `Public/New-GenAIFeature.ps1` | MOD — one cli-provider guard at top |
| `Public/Start-GenAIChat.ps1` | MOD — provider init from POWERGENAI_PROVIDER; /clear resets claude session |
| `CLAUDE.md` | MOD — golden rule 2 rewrite + provider docs |
| tests | NEW: Private.Providers.Tests.ps1, Private.ClaudeTurn.Tests.ps1; MOD: rest/stream-call URL assertions, header, models, chat-turn routing |

### Testing strategy

- Registry/resolve: table contents; openwebui without env throws actionable; claude without
  CLI on PATH throws; POWERGENAI_OLLAMA_URL override respected; stark default when env unset.
- HTTP generalization: mock Invoke-RestMethod and assert the EXACT URI + Authorization header
  per provider (stark assertions = the pre-change values, proving byte-identity).
- Claude turn: mock Invoke-GenAIClaudeCliProcess — first-turn args (safety flags present,
  no --resume), resumed-turn args (--resume <id>), stdin content (flattened history first
  turn, bare input later), session id persistence, usage mapping, is_error handling, the
  failed-resume retry-once-with-history path, exit-code handling.
- Chat-turn routing: cli provider skips Invoke-GenAIStreamCall entirely (Times 0), commits
  history on success, no poison on failure.
- /provider: listing, switching, state resets, invalid name error. /models per provider.
- Buildfeature guard: claude provider -> notice + no gateway/CLI calls.
- The real CLI/endpoints are NEVER invoked in CI.

### Out of scope

- Streaming for the claude provider (stream-json documented as future); porting /buildfeature
  to the claude provider; provider-specific params (num_ctx etc. — research: not settable via
  Ollama's /v1 anyway); embeddings; multiple simultaneous providers; persisting provider
  choice across sessions (env var covers it).

### Acceptance criteria

1. Full CI green; lint baseline (5/0).
2. STARK byte-identity: with no provider env/commands, every existing test passes UNCHANGED
   (URL/auth assertions prove the request shape) and the header looks identical.
3. Provider matrix unit-proven: ollama/openwebui URI+auth+paths exact per research; required-
   env validation actionable; claude readiness check.
4. Claude turn unit-proven: safety flags ALWAYS present (`--tools ""`, `--disallowedTools
   mcp__*`, `--safe-mode`), stdin prompts, session threading + failed-resume recovery, usage
   mapping, history-commit semantics.
5. /provider /models /clear behaviors per design; buildfeature guard on cli provider.
6. IL5 invariants intact; CLAUDE.md golden rule 2 rewritten to the provider-layer rule.
