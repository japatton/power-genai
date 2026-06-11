# /buildfeature v2 — Structured Output, Deep Static Validation, Model Strategy

**Date:** 2026-06-10
**Status:** Approved (Approach B)
**Goal:** Fewer errors and more functionality when `/buildfeature` generates a feature from the
models (`gemini-3.1-pro-preview` for generation, `gemini-3.5-fast` for critique).

## Problem

The user reports three failure classes with `/buildfeature` today, in priority order:

1. **Saved but broken** — the feature passes AST validation and saves, then errors at runtime
   (hallucinated cmdlets, bad parameters, PS7-only syntax, wrong gateway usage).
2. **Wrong/weak features** — builds clean but underdelivers on the request (quality).
3. **Validation retry loops** — the model re-declares scaffold, omits the code fence, or emits
   syntax errors, burning the 3 attempts.

Gateway/transport errors are NOT a pain point and are addressed only opportunistically.

## Research findings (drives the design)

The STARK API OpenAPI 3.1 spec (provided by the user from the GenAI API documentation) documents a
**minimal** OpenAI-compatible surface:

- `ChatCompletionRequest`: **`model`**, **`messages`** (required); **`max_tokens`**, **`stream`**,
  **`temperature`** (optional). Nothing else — no `response_format`, no `tools`, no
  `stream_options`.
- `ChatMessage`: `{ role: string, content: string }` (content is a plain string).
- Documented errors: `400` invalid request body, `401` auth, `403` insufficient scope for model,
  `404` model not found/enabled, `429` rate limit (with `X-RateLimit-Limit-Tokens`,
  `X-RateLimit-Remaining-Tokens`, `X-RateLimit-Limit-Requests`, `X-RateLimit-Remaining-Requests`
  headers), `502` upstream LLM error.

Evidence the gateway forwards bodies **loosely** rather than strictly validating: the
nested-messages bug (fixed in c915f6e) produced a **502 upstream error**, not a 400 gateway
rejection — the malformed body reached the upstream LLM. Undocumented fields therefore *may* pass
through to the upstream Gemini OpenAI-compatibility layer, which **does** support
`response_format: {type: json_object|json_schema}` in real-time mode
([Gemini structured outputs](https://ai.google.dev/gemini-api/docs/structured-output),
[JSON Schema announcement](https://blog.google/innovation-and-ai/technology/developers-tools/gemini-api-structured-outputs/),
[GCP MaaS structured output](https://docs.cloud.google.com/gemini-enterprise-agent-platform/models/maas/capabilities/structured-output)).
Constrained JSON output eliminates the free-text-parsing failure class
([OpenAI structured outputs](https://platform.openai.com/docs/guides/structured-outputs)).

**Conclusion:** structured output is a *probe-and-fallback* opportunity, never a dependency.
`temperature` and `max_tokens` are documented and guaranteed — use them unconditionally.

## Constraints (non-negotiable)

- Windows PowerShell 5.1 syntax only; pure-ASCII source unless UTF-8 BOM'd (encoding guard).
- One gateway path (`Invoke-GenAIRestCall`); raw hashtable to `-Body`; no external endpoints.
- No hardcoded model ids — `(Get-GenAIDefaultModel)` and the new `Get-GenAIFastModel` (env-driven).
- **IL5 governance:** confirm-before-save gate and append-only audit log stay. **Static-only
  verification** — generated code is NEVER executed by the pipeline; the only execution is the
  human invoking the command after save + `/reload`. No test path executes generated code either.

## Design

### 1. Format layer — JSON envelope, probed once, fence fallback

**New Private `Test-GenAIJsonModeSupport`** — returns `$true`/`$false`, cached in
`$script:genAIJsonModeSupported` (`$null` = not yet probed):

- Probe request: build model, `messages = @(@{ role='user'; content='Reply with the JSON object {"ok":true} and nothing else.' })`,
  `response_format = @{ type = 'json_object' }`, `temperature = 0`, `max_tokens = 50`.
- `$true` iff the call returns HTTP 200 AND `choices[0].message.content` parses as JSON
  (`ConvertFrom-Json` in a try/catch).
- Any exception or unparseable content → `$false` (Write-Verbose the reason). Probe runs at most
  once per module import; a `-Force` switch re-probes.

**Envelope (JSON mode).** The model must return exactly one JSON object:

```json
{
  "command": "weather",
  "description": "Show weather for a city",
  "commandType": "Action",
  "body": "<PowerShell statements>",
  "testHint": "/weather Tokyo"
}
```

`commandType` is `"Action"` or `"Prompt"` (defaults to Action if missing/invalid). `testHint` is
optional. Build calls in JSON mode include `response_format = @{ type = 'json_object' }`.

**Fence mode (fallback).** The existing `COMMAND:` / `DESCRIPTION:` / single ```` ```powershell ````
block contract, extended with optional `COMMANDTYPE:` and `TESTHINT:` lines. Functionality parity
with JSON mode.

**`Test-GenAIFeatureBody` auto-detects the format:** (1) try `ConvertFrom-Json` on the trimmed
`AiText`; (2) if that fails and a fenced block's content parses as JSON — models sometimes fence
their JSON even in JSON mode — use that; an object with a `body` property → envelope path;
(3) otherwise the existing regex extraction. One entry point; existing tests remain valid.

**Both modes, every build/retry/critique call:** `temperature = 0.2`, `max_tokens = 4000`
(named constants in `New-GenAIFeature`).

### 2. Deep static validation (all in `Test-GenAIFeatureBody`, all static)

Existing checks stay. New checks on the assembled AST, in severity order:

| Check | Rule | Severity |
|---|---|---|
| Command resolution | Every `CommandAst` command name must resolve via `Get-Command` (module scope sees private helpers). Skip `& $var` dynamic invocations. | **Hard issue** |
| Parameter validation | For resolved Cmdlets/Functions with a non-empty `Parameters` collection: every `CommandParameterAst` name must match a parameter or alias exactly, or be an unambiguous prefix. Skip Applications and simple functions with no metadata. | **Hard issue** |
| STARK body schema | Any `HashtableAst` containing BOTH `model` and `messages` keys is a gateway body: keys must be within `{model, messages, max_tokens, stream, temperature}`. Unknown key → warning naming the STARK spec (gateway may pass extras through, so not hard). | Warning |
| PS7-only syntax | With string/comment token extents stripped: `??`, `??=`, `?.`, `?[`, and ternary `? :` patterns → warning ("breaks Windows PowerShell 5.1"). Heuristic, so not hard. Matters because the module may be validated under PS 7 whose parser accepts these. | Warning |
| Non-ASCII body | Any char > 0x7F in the body → warning (repo ASCII convention; saved file is BOM'd so it parses, but console output may mangle). | Warning |
| Prompt double-call | `commandType = Prompt` body that calls `Invoke-GenAIRestCall`/`Invoke-GenAIStreamCall` → warning (the dispatcher already sends the returned prompt to the AI). | Warning |

### 3. Model strategy — pro generates, fast critiques

- Generation/retries: the existing `$Model` param (default `Get-GenAIDefaultModel`).
- **New Private `Get-GenAIFastModel`**: returns `$env:GENAI_FAST_MODEL` if set, else
  `(Get-GenAIDefaultModel)`. The user sets `GENAI_FAST_MODEL=gemini-3.5-fast`.
- **New Private `Get-GenAIFeatureCritique`**: one buffered call on the fast model. System prompt:
  PowerShell 5.1 reviewer, find **runtime-breaking** problems only (not style), return JSON
  `{"verdict":"ok"|"revise","issues":["..."]}`. JSON mode when supported; else parse the first
  `{...}` block leniently. Returns `@()` on ANY failure (transport, parse) — the critique layer is
  advisory and never blocks a build.
- **Flow:** after static validation passes → critique. If issues: at most **one** revision round on
  the generation model (critique findings injected as the retry prompt), then re-validate +
  re-critique. Critique issues that persist after that single revision are shown as `NOTE`s at the
  confirm gate — the human judges. Critique does not consume the 3 generation attempts.

### 4. Smarter generated features

- **Prompt-type scaffold.** When `commandType = Prompt`, the assembled file registers with
  `-Type 'Prompt'` and the wrapper returns the body's output string (the dispatcher sends it to the
  AI), mirroring the `/triage-*` pattern. Action stays the default.
- **`--example <command>`.** `New-GenAIFeature` extracts `--example\s+(\S+)` from the input
  (remainder = description). The named slash command's backing function is resolved via the
  existing `Get-GenAIActionFunction` and its definition (capped at 4 KB) is injected into the
  system prompt as a reference pattern. Unresolvable → print a note, continue without.
- **STARK contract card** appended to the system prompt (~10 lines): the 5 documented body fields
  with types, "pass a raw hashtable to -Body (the gateway serializes)", `(Get-GenAIDefaultModel)`
  rule, and the documented error semantics. Gateway calls correct by construction.

### 5. Pipeline UX + error clarity

- **Diff preview on overwrite:** when the target `.ps1` exists, show a `Compare-Object` line diff
  (old `<` / new `>` markers, capped at 40 difference lines + a summary count) at the confirm gate.
- **New Private `Get-GenAIGatewayErrorHint`:** maps a gateway failure to
  `@{ Status; Hint; RetryAfterSeconds }`. Raw parameter set (`-StatusCode`, `-Headers`,
  `-Message`) is pure and fully unit-tested; an `-ErrorRecord` set extracts status/headers from a
  `WebException` response then delegates. Hints: 400 "gateway rejected the request body",
  403 "API key lacks scope for this model", 404 "model not found or not enabled",
  429 "rate limited" (`RetryAfterSeconds` from `Retry-After` header when present, capped at 30),
  502 "upstream LLM error". `New-GenAIFeature` uses it in its transport-failure path (429 waits
  `RetryAfterSeconds` instead of the fixed backoff); the rest of the CLI can adopt the helper
  later (out of scope here).
- **`testHint` after save:** prints `Try: <hint>  (type it yourself - nothing runs automatically)`.
- **Audit record** gains: `commandType`, `jsonMode` (bool), `critiqueIssues` (array), `testHint`,
  `exampleUsed` (command name or empty). Append-only JSONL unchanged otherwise.

### 6. Components

| File | Change |
|---|---|
| `Private/Test-GenAIJsonModeSupport.ps1` | NEW — session-cached `response_format` probe |
| `Private/Get-GenAIFastModel.ps1` | NEW — env-driven critique model id |
| `Private/Get-GenAIFeatureCritique.ps1` | NEW — advisory fast-model critique (never throws) |
| `Private/Get-GenAIGatewayErrorHint.ps1` | NEW — classify gateway errors (pure core) |
| `Private/Test-GenAIFeatureBody.ps1` | MOD — envelope auto-detect; commandType/testHint; command-resolution, parameter, STARK-schema, PS7-syntax, non-ASCII, Prompt-double-call checks; Prompt scaffold |
| `Public/New-GenAIFeature.ps1` | MOD — temperature/max_tokens constants, JSON/fence prompt variants, STARK card, `--example`, critique wiring, diff preview, error hints, testHint print, audit fields |

**Data flow:** `/buildfeature <desc> [--example <cmd>]` → probe (once/session) → system prompt
(mode variant + STARK card + optional example source) → gateway (temp 0.2, max_tokens 4000)
→ parse (envelope|fence) → assemble scaffold (Action|Prompt) → static validation → [hard issues →
retry, ≤3 attempts] → critique (fast model, ≤1 revision) → confirm gate (diff if overwrite,
warnings + critique NOTEs) → save (UTF-8 BOM via `Set-Content -Encoding UTF8` on PS 5.1) →
testHint → audit.

**Error handling:** transport failures still don't consume attempts (existing behavior); 429 waits
the hinted seconds; envelope JSON that fails to parse → validation issue → retry instructs the
model to return a single valid JSON object; critique failures → skipped silently.

### Testing strategy

- All gateway calls mocked (`Invoke-GenAIRestCall`); no network, no real host changes, and no test
  executes generated code (governance assertion).
- New unit tests: probe tri-state + caching + fallback on 400/502; fast-model env fallback;
  error-hint mapping incl. Retry-After; critique parse/failure-swallowing; envelope parsing (valid,
  malformed JSON, missing fields); command-resolution hard issue (hallucinated cmdlet); parameter
  hard issue; STARK unknown-key warning; PS7-syntax warning; Prompt scaffold emission +
  double-call warning.
- `/buildfeature` e2e (mocked): JSON-mode happy path (Action + Prompt), fence fallback path,
  critique-revision path, `--example` injection, diff-on-overwrite, audit fields present.
- Existing 163 tests must stay green; lint 0 errors; encoding guard green.

### Out of scope

- `tools`/function-calling, multi-turn agentic build loops, auto-generated Pester tests per feature.
- Adopting `Get-GenAIGatewayErrorHint` outside `/buildfeature` (helper is built reusable; CLI-wide
  adoption is the existing "gateway robustness" backlog item).
- Any execution of generated code by the pipeline or tests.

### Acceptance criteria

1. With a mocked JSON-mode gateway, `/buildfeature` produces a valid Action feature AND a valid
   Prompt feature end-to-end with `attempts = 1`.
2. Probe failure (mocked 400/502) → fence mode automatically; build still succeeds.
3. A body calling a nonexistent cmdlet or a bad parameter name fails validation with a hard issue
   and the retry prompt names it.
4. A generated gateway body containing an undocumented key (e.g. `response_format`) yields a
   warning citing the STARK spec.
5. Critique issues trigger exactly one revision; persistent issues surface as NOTEs at the gate.
6. Confirm gate and audit log behave as before, with the new audit fields populated.
7. Full suite + lint + encoding guard green.
