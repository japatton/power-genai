# UI Target — Claude Code CLI parity for the PowerGenAI TUI

**Status:** Vision / backlog (not yet scheduled). Captured 2026-06-16 from two Claude Code CLI
screenshots the user set as the look-and-feel target for future PowerGenAI TUI work.

This is a **direction**, not a spec. Each item below becomes its own brainstorm → spec → plan when
picked up. The goal: make PowerGenAI's full-screen TUI render AI output and tool activity with the
same polish Claude Code does in a terminal — bordered tables, collapsible tool output, a richer
status spinner, and a task panel — while staying inside the IL5 deploy boundary and the pure
state-machine architecture.

## Where PowerGenAI is today (baseline)

- TUI: persistent header (model / STREAM / JSON / turns badges via `Update-GenAITuiHeader`), owned
  scrollback, mouse selection, pinned input row, sixel `[~_~]` logo, braille spinner
  (`Start-GenAISpinner`).
- Markdown: `Format-AIResponse` + `Get-GenAILineColor` colorize **line by line** (headings, lists,
  fences, blockquotes). **No table rendering** (pipe rows print raw), **no inline-span color**
  (inline code / bold inside a line aren't individually colored).
- Pure engine: `Convert-GenAITuiEvent → Update-GenAITuiState → Get-GenAITuiFrame → Get-GenAITuiRowDiff`
  over thin native/render layers. Output sink: `Write-GenAIOutput` (TUI buffer when active, else
  Write-Host).
- No task/todo panel; no per-turn elapsed/token status line; no recap line.

## Target elements (from the screenshots)

### 1. Box-drawing bordered tables  — highest visual impact
**✅ Implemented 2026-06-18** via `Format-GenAITable` (bordered, width-fit, ellipsis-truncating,
colored cells) fed through the segment-line model; see
`docs/superpowers/specs/2026-06-18-rich-segment-lines-design.md`.

Markdown pipe-tables should render as real bordered tables: `┌─┬─┐ │ ├─┼─┤ └─┴─┘`, padded/aligned
columns, a styled header row, and **colored cell content** (status glyphs + inline code keep their
color inside cells). This is the single biggest gap — the screenshots lean on tables heavily
(status grids, the Change/Why/Undo plan table).
- Touches: a new pure `Format-GenAITable` (parse a pipe-table block → bordered rows) invoked from
  `Format-AIResponse`; column-width fit to the TUI width with ellipsis/“wrap last column”.
- Pure + unit-testable (string in → bordered string[] out). Note the existing markdown colorizer is
  per-line; tables are multi-line, so `Format-AIResponse` needs a small block-aware pass.

### 2. Status-glyph cells with semantic color
**✅ Implemented 2026-06-18** in `Get-GenAIInlineSegment` (✅✔→Green, ⚠️→Yellow, ❌✖→Red), applied
both inline and inside table cells; ASCII/monochrome degradation gated by `Test-GenAIColorSupported`.

`✅ ⚠️ ❌ ✔ ■` used as status markers in cells and inline (e.g. "✅ Gone", "⚠️ Still there"). Map a
small glyph vocabulary to colors (green/yellow/red). Must degrade to ASCII when
`POWERGENAI_NOCOLOR` / no-VT (mirror `Test-GenAIColorSupported`).

### 3. Inline-span colorization (code / bold) within a line
**✅ Implemented 2026-06-18** in `Get-GenAIInlineSegment` (inline `` `code` ``→Cyan, `**bold**`→White,
markers stripped), rendered via the segment-aware `ConvertTo-GenAITuiVisualLine` +
`Format-GenAISegmentRow`. Italics (`*x*` / `_x_` → `emphasis`) and links (`[text](url)` → a `link`
label + a visible `notice-dim` ` (url)`; bare URLs → `link`) landed 2026-07-07 as color roles.

Color inline `` `code` `` spans (purple/blue) and **bold** distinctly inside prose and cells, not
just whole-line styles. Green for command/tool output text. Extends `Get-GenAILineColor` →
a span-aware tokenizer (keep it pure).

### 4. Tool / command output as a collapsible tree block
The screenshots render each tool call as `● <Tool>(<short args>…)` with an `L`/`└` connector to its
result lines, and a **collapsible** tail: `… +N lines (ctrl+o to expand)`. PowerGenAI analogues:
`!`/`/run` local command output, and `/buildfeature` generation streaming.
- Render local-command and build output in this tree style (bullet + truncated invocation + indented
  result), with a fold for long output and a key to expand.
- Touches: the dispatcher’s command-output path + a TUI “foldable block” concept in
  `Get-GenAITuiFrame` (state: collapsed/expanded per block).

### 5. Richer status spinner line
Target: `✳ <PlayfulVerb>… (18s · ↓ 623 tokens)` with a sub-line `└ Next: <action>`, and a completed
form `✳ <Verb> for 1m 46s`. So: animated playful verb (varied — “Cogitated”, “Baked”, “Swooping”),
**elapsed time**, **token count** (↓ output tokens, streamed), and a **next-action hint**.
- PowerGenAI already streams tokens (`ConvertTo-GenAIStreamLine`) and times turns (header timing) —
  feed elapsed + running token count into the spinner. Extends `Start-GenAISpinner` (it currently
  shows only the braille frames).

### 6. Thinking-time completion line
A one-line marker after a turn’s “thinking”: `✳ Cogitated for 33s` (verb varies). Cheap; pairs with #5.

### 7. Periodic recap line
Italic gray `✳ recap: <one-line session state> (disable recaps in /config)` shown every so often
(Claude throttles to ~1/24h). For PowerGenAI: an opt-out, throttled one-liner summarizing the active
role / model / what the session is doing. Likely a fast-model one-liner (reuse the
`Invoke-GenAIBuildCall` + `Get-GenAIFastModel` pattern) or a static compose; gated by a `/config`-style
toggle.

### 8. Task / todo panel
`ctrl+t` toggles a panel: `N tasks (a done, b in progress, c open)` with **green ✔ + strikethrough**
for done, an **orange ■** for in-progress, plain for open. PowerGenAI has no task model yet — this is
the largest new subsystem: a pure task-list state + a TUI panel region + a toggle key + slash
commands to add/advance/clear. Scope carefully (could be its own multi-feature track).

### 9. Contextual hint line under the input
A dim hint row beneath the pinned input: `esc to interrupt · ctrl+t to show tasks · ← for agents`,
contextual to the current mode (streaming vs idle vs task-panel open). Small, high-polish win;
slots into `Get-GenAITuiFrame`’s input/status rows.

### Themes / output styles — *implemented (2026-06-18)*

The whole-line and inline colorizers, the TUI chrome, and the startup banner accent now resolve
through a **semantic-role color model** rather than literal `ConsoleColor` names: each colorizer emits
a role (`heading`, `code`, `glyph-ok`, `header-title`, `notice-warn`, …) and the active theme maps
that role to RGB. `Get-GenAIThemeColorMap` emits **truecolor** (24-bit SGR) on capable terminals and
falls back to the nearest of the 16 ConsoleColors (`ConvertTo-GenAINearest16`) otherwise. `/theme`
and `$POWERGENAI_THEME` switch themes; built-ins are **default / mono / high-contrast / nord /
solarized-dark**, and users can drop JSON theme files in `%APPDATA%\PowerGenAI\Themes\`. Missing roles
inherit from the default theme (`Resolve-GenAITheme`), so partial user themes are safe.

## Rough sequencing (smallest, highest-impact first)

1. **Bordered tables (#1)** + **status glyphs (#2)** + **inline-span color (#3)** — pure renderer
   work, no new state, immediately visible on every AI reply with a table. Best first track.
2. **Spinner with elapsed/tokens/next (#5)** + **thinking-time line (#6)** + **contextual hint (#7
   wording in the input row, #9)** — small state additions, reuse existing timing/token plumbing.
3. **Collapsible tool/command blocks (#4)** — needs a foldable-block concept in the frame; medium.
4. **Recap line (#7)** — small, opt-out, fast-model or static.
5. **Task panel (#8)** — largest; its own track if/when wanted.

## Constraints (unchanged)

- IL5 deploy boundary: renderer code ships (`Private/`, `Public/`); `docs/` (this file) does not.
- Pure brain stays pure + unit-tested; native/render layers stay thin/CI-untested.
- Color/sixel/animation all gate through `Test-GenAIColorSupported` / `Get-GenAITerminalCapability`
  with `POWERGENAI_NOCOLOR` / `POWERGENAI_NOSIXEL` / `POWERGENAI_NOANIM` opt-outs and ASCII fallbacks.
- No hardcoded model ids; any model call goes through the provider choke points.
