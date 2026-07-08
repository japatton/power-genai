# Polish nice-to-haves: run vocabulary, rich markdown, task cockpit — Design

**Date:** 2026-07-07
**Status:** Approved (user: "Complete the nice-to-haves"). Grounded in `.git/sdd/nicetohave-survey.md`
(verbatim seams). Three independent features, three branches, shipped in rising-risk order:
**A** `feature/nth-a-runvocab`, **B** `feature/nth-b-richmd`, **C** `feature/nth-c-cockpit`.
Fable 5 orchestrates; Opus 4.8 implements.

## A — /task run output vocabulary (smallest)

The run output predates the task panel and doesn't share its vocabulary; the apply gate names only a
step NUMBER.

1. `Format-GenAITaskRunProgress` step header: `• [n/total] Step n: <desc>` → `▸ [n/total] <desc>`
   (`[char]0x25B8`, the panel's active glyph; the redundant "Step n:" drops — the bracket already
   carries it).
2. The step-runner's outcome lines adopt the panel glyphs: applied → `✓` prefix, skipped → `–`
   (`0x2013`), failed → `✗` (`0x2717`), declined/stop keeps `■`. Message TEXT stays otherwise
   identical (survey has each exact string); colors stay the file's ConsoleColor names.
3. The apply gate prompt (survey L570: `Apply N file change(s) for step <n>? (y apply / s skip / N
   stop)`) gains the step description: `... for step <n> '<desc>'? ...` with `<desc>`
   ellipsis-truncated to 40 chars — the run-all `-Quiet` path suppresses the separate desc line, so
   the gate is where the user must see WHAT they're approving.

Tests: formatter exact strings; gate-prompt content (mocked `Read-GenAIPrompt` captures the prompt);
outcome-line assertions updated ONLY where the glyph changed (document each). One task.

## B — rich markdown: italics + links (colorizer layer)

Binding constraint from the survey: segments are `@{ Text; Color=<role> }` and the wrap slicer
rebuilds ONLY those keys — any style/href channel would be silently dropped at wrap. So italics and
links are COLOR-differentiated roles, not SGR styles (a style channel is a future, deeper change).

1. **New theme roles** `emphasis` and `link` in the DEFAULT theme (`Get-GenAIThemeRegistry`); other
   built-ins/user themes inherit via the existing missing-role fill (`Resolve-GenAITheme`). Sensible
   defaults: `emphasis` a soft distinct tone; `link` a classic blue/cyan distinct from `code`.
2. **`Get-GenAIInlineSegment`** detects, IN THIS PRECEDENCE (the alternation must not let italics eat
   bold): inline code (existing) → `**bold**` (existing) → `*italic*` / `_italic_` (single markers,
   no whitespace-only content, `\*[^*\s][^*]*\*` shape) → markdown links `[text](url)` → bare URLs
   (`https?://\S+`). Emission: italics → `@{ Text = <inner>; Color = 'emphasis' }` (markers
   stripped, like bold); `[text](url)` → TWO segments: `@{ Text = <text>; Color = 'link' }` +
   `@{ Text = ' (' + <url> + ')'; Color = 'notice-dim' }` (the URL stays visible — no OSC-8, no
   hidden metadata, so width/selection/copy math is untouched); bare URLs → one `link` segment,
   text unchanged.
3. Existing behaviors byte-identical: code/bold/glyph detection, plain-text passthrough, and every
   current test unchanged.

Tests: each new pattern; precedence (bold not eaten by italics; code wins inside backticks);
link two-segment emission; bare URL; a mixed line. Theme roles present + inheritance. One task
(+docs ride along).

## C — interactive task cockpit (the meaty one)

Deepens the view-only task panel into the session panel's interaction model — a faithful MIRROR of
the existing, proven path (converter nav → reducer effect → loop dispatch), reusing the gated
command layer for every action (no new execution: the actions ARE `/task run` / `/task step skip|
reset`, gates and prompts intact).

1. **Focus model (converter/reducer, mirrors Ctrl+S):** `Ctrl+T` cycles: not-task-mode → task mode
   (today's behavior); task-mode-visible → `TaskPanelFocus`; focused → `TaskPanelBlur`. When focused,
   the panel owns keys: `Up`/`Down` → `TaskPanelMove` (selection over the SNAPSHOT's step list);
   `Enter` → effect `@{ Type = 'TaskRun' }` (runs the NEXT actionable step — selection is
   informational for run, exactly like `/task run`); `s` → `@{ Type = 'TaskStep'; Verb = 'skip';
   Num = <selected 1-based> }`; `r` → `... Verb = 'reset' ...` (the retry lever); `Esc`/`Ctrl+T` →
   blur; all other keys swallowed while focused (session-panel convention).
2. **State:** `TaskPanel` gains `Selected` (int) + `Focused` (bool); `TaskPanelFocus` selects the
   active/next step by default.
3. **Render:** `Format-GenAITaskSidebar` gains `-Selected -Focused` and marks the selected STEP row
   `Inverse = $true` when focused (the session sidebar's exact mechanism); the visible window biases
   to keep the SELECTED step visible when focused (active-centered when not).
4. **Loop dispatch:** new effects handled beside `SwitchSession`: invoke the registered `task`
   command's action UNCAPTURED (`& $cmdInfo.Action 'run'` / `'step skip <n>'` / `'step reset <n>'`)
   with the same spinner/repaint treatment the interactive-command path uses; blur before running so
   prompts (`Read-GenAIPrompt` gates) behave normally; refresh the snapshot after (the existing
   post-`task` refresh already does).
5. Terminal tasks: the command layer's existing guards refuse — the cockpit inherits them for free.

Tests: converter mappings (focused nav incl. swallow + the Ctrl+T cycle), reducer cases + effect
emission, sidebar selection render + window bias; the loop dispatch is the CI-untested layer
(source-inspection guard per convention). Two tasks (pure brain; wiring+docs).

## Governance (IL5)

A/B: pure presentation. C: every action routes through the EXISTING gated `/task` command layer —
no new execution paths, no gate changes; keyboard shortcuts are alternative spellings of commands
the user already types. No new commands/env vars anywhere (README/help coverage unaffected; docs
updated for the cockpit keys + markdown additions).
