# `/apply` on the claude provider: honor `/model` + surface real errors — Design

**Date:** 2026-07-04
**Status:** Approved (user: "do the proper fix, merge, push and redeploy").
**Branch:** `fix/claude-buildcall-model-and-errors` (off `main`).

## Problem

On the **claude** provider, `/apply` (and `/buildfeature`, and the AI-drafted bare `/git commit`) failed
with the opaque message:

```
* apply: claude CLI failed (exit 1).
```

Root cause (two independent defects in `Private/Invoke-GenAIBuildCall.ps1`, the shared build choke point):

1. **The user's `/model` selection is ignored.** These callers pass `-Model (Get-GenAIDefaultModel)`, the
   hardcoded gateway constant `gemini-3.1-pro-preview`. The cli branch only forwards `--model` when the id
   matches `^(sonnet|opus|haiku|fable|claude-)`; the gateway id doesn't, so **no `--model` is passed and the
   claude CLI silently uses its own configured default model.** That default was Fable 5, which was over its
   usage limit → HTTP 429 → the CLI exits non-zero. Setting `/model opus` had no effect because the build
   path never reads `$script:genAIActiveModel` (only chat turns do).

2. **The real error is discarded.** On a 429 the CLI prints a JSON result to **stdout** with the human
   message (`"You've reached your Fable 5 limit…"`) *and* exits non-zero. But the code throws on
   `ExitCode -ne 0` **before** parsing that stdout, so the caller only ever sees "exit 1". (The process
   wrapper separately routes the CLI's own stderr to `$null`, so stdout is the only place the detail
   survives — and it does survive, unused.)

## Fix (both in `Private/Invoke-GenAIBuildCall.ps1`, cli branch only)

1. **Prefer the active `/model` selection.** Resolve the claude `--model` as: the session's
   `$script:genAIActiveModel` if it is a claude-family id; else the passed `$Model` if it is a claude-family
   id; else omit `--model` (unchanged fallback — the CLI's configured default). This makes `/model opus`
   actually drive `/apply` on the claude provider, and stops the gateway constant from silently pinning the
   call to whatever the CLI defaults to.

2. **Surface the CLI-reported detail.** On `ExitCode -ne 0`, attempt to parse `$r.StdOut` as JSON and throw
   `"claude CLI failed: <result>"` using its `result` field; if stdout is empty/unparseable, fall back to
   `"claude CLI failed: exit <n>"`. The existing exit-0-but-`is_error` check is retained.

## Non-goals / scope

- **cli branch only.** The http path (`stark`/`ollama`/`openwebui`) is unchanged — on STARK the gateway
  constant is the correct model id, and touching that path risks the IL5 default. Callers still pass
  `Get-GenAIDefaultModel`; the model-preference logic lives entirely in the build choke point.
- No new execution, no new gates, no governance change — this is an output/argument fix on an existing
  provider call. Generated code is still never executed.
- The parallel opacity in `Invoke-GenAIClaudeTurn` (chat path) is **out of scope** here; chat already honors
  `/model`, and its error surface can be a later follow-up.

## Testing

`tests/Private.BuildCall.Tests.ps1` (extend; reset `$script:genAIActiveModel` in Before/AfterEach for
determinism):

- cli path forwards `$script:genAIActiveModel` as `--model` when it is claude-family, even though the passed
  `-Model` is the non-claude gateway constant.
- cli path omits `--model` when neither the active nor the passed model is claude-family (preserves the
  current default-fallback behavior).
- a non-zero exit whose stdout carries `is_error/result` throws a message containing that detail (e.g.
  `*Fable 5 limit*`).
- the existing "cli build failures throw" (empty stdout) still throws `*CLI failed*` (exit-code fallback).

Full Pester suite + PSScriptAnalyzer: **0 Error-severity**.
