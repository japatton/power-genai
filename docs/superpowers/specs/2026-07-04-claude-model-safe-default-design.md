# Claude provider: never ride the CLI's ambient default model — Design

**Date:** 2026-07-04
**Status:** Approved (user: "knock out that follow up").
**Branch:** `fix/claude-model-safe-default` (off `main`).

## Problem

Follow-up to `2026-07-04-claude-buildcall-model-and-errors`. Both claude-provider call paths forward
`--model` only when the active model id is claude-family, and **omit it otherwise** — falling back to the
claude CLI's own configured default model:

- `Private/Invoke-GenAIBuildCall.ps1` (build path: `/apply`, `/buildfeature`, AI `/git commit`)
- `Private/Invoke-GenAIClaudeTurn.ps1:28-30` (chat path)

On a fresh claude-provider session (no explicit `/model` yet — `$script:genAIActiveModel` is still the
gateway constant `gemini-3.1-pro-preview`), `--model` is omitted and the CLI uses its default, which was
Fable 5 — over its 429 usage limit. So a brand-new session hits the rate-limited default for both chat and
build until the user manually runs `/model <claude-family>`.

## Fix

A single shared resolver, and both paths **always** pass an explicit `--model` (never rely on the CLI's
ambient default).

### New helper: `Private/Resolve-GenAIClaudeModel.ps1`

```
Resolve-GenAIClaudeModel -Candidate <string[]> -> <string>
```

Returns the first `Candidate` that is a claude-family id (`^(sonnet|opus|haiku|fable|claude-)`); else
`$env:POWERGENAI_CLAUDE_MODEL` when it is claude-family; else the literal safe default `'sonnet'`. Never
returns empty/whitespace. Pure (its only ambient input is the env var); no IO.

**Precedence:** in-session `/model` selection (`$script:genAIActiveModel`) → (build only) the passed
`-Model` → `$env:POWERGENAI_CLAUDE_MODEL` → `'sonnet'`.

Rationale for `sonnet`: a capable, economical, widely-available default for one-shot code generation and
chat; the dev overrides per-session with `/model opus|haiku` or globally with `POWERGENAI_CLAUDE_MODEL`.

### Call-site changes

- `Invoke-GenAIBuildCall.ps1` (cli branch): replace the active→passed→omit block with
  `$cliArgs += @('--model', (Resolve-GenAIClaudeModel -Candidate @($script:genAIActiveModel, $Model)))`.
- `Invoke-GenAIClaudeTurn.ps1`: replace the `if (... -match ...) { $baseArgs += '--model' ... }` with
  `$baseArgs += @('--model', (Resolve-GenAIClaudeModel -Candidate @($script:genAIActiveModel)))`.

## Scope / non-goals

- **cli/claude provider only.** The http path (STARK/ollama/openwebui) is unchanged — it still sends
  `$Model` in the request body; STARK's `gemini-3.1-pro-preview` is correct there.
- No new execution, no new gates, no governance change — an argument-value change on existing provider
  calls. Generated code is still never executed. Ships to IL5 with the claude provider still a dev-only
  backend.
- The error-surfacing from the prior fix is untouched.

## Testing

- **New** `tests/Private.ClaudeModel.Tests.ps1`: first claude-family candidate wins; a non-claude candidate
  is skipped; `POWERGENAI_CLAUDE_MODEL` is used when no candidate is claude-family; a non-claude env var is
  ignored; empty/whitespace/`$null` candidates fall through to `'sonnet'`; the ultimate default is `'sonnet'`.
- **Update** `tests/Private.BuildCall.Tests.ps1`: the "omits `--model` when neither is claude-family" case
  now asserts `--model sonnet` is forwarded (behavior intentionally changed).
- **Update** `tests/Private.ClaudeTurn.Tests.ps1:88` ("does not pass `--model` for a non-claude model id"):
  now asserts `--model sonnet` is forwarded. The active-model-wins cases (`sonnet`) are unaffected.
- Full Pester suite + PSScriptAnalyzer: **0 Error-severity**.
