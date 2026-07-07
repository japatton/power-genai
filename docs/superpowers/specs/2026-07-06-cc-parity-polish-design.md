# Claude-Code-parity polish sweep — Design (3 sub-projects)

**Date:** 2026-07-06
**Status:** Approved (user directive: full autonomous sweep, no per-decision input — "polish parity of
Claude Code CLI ... use your creativity ... look pleasant. Start from the moment a user runs
Start-GenAIChat"). Orchestrated on Fable 5; implemented by Opus 4.8 subagents via the established
spec → plan → subagent-driven → review → merge/push/redeploy cycle, one cycle per sub-project.

## Context (grounded in the 2026-07-06 pipeline survey — `.git/sdd/cc-polish-survey.md`)

The TUI's bones are right, but the last mile diverges from the Claude Code CLI feel:
- **Wrapping is hard mid-word.** Lines wrap at frame time in `Get-GenAITuiVisualRowsForLine`
  (`Private/ConvertTo-GenAITuiVisualLine.ps1:34-41`) by slicing at exactly the content width. Segments
  and selection already survive this (sliced per visual row); the visual-row cache is width-keyed, so
  resize reflow is automatic. One pure function is the single choke point.
- **The thinking indicator is a bare spinner.** `Start-GenAISpinner` is a ThreadJob rewriting
  braille + `" thinking"` at row H-1 every 80ms; streaming is line-buffered (emits on `\n`), so the
  spinner is what covers all dead air. No verb, no elapsed time.
- **Input is a single row** with horizontal scroll — long input disappears off-screen; no wrap, no box.
- **File writes announce a count, not files.** `/apply` and `/task run` print "Applied N file(s)";
  the per-file story lives only in the audit log.
- **Reply chrome is flat.** User echo is `'> '+input` (role `user-echo`) with no separation; the AI
  reply streams with no marker and no breathing room.

## Goals

Claude-Code-CLI-feel parity for: word-boundary wrapping (output), a live thinking/status line,
per-file "touched a document" feedback, wrapped multi-row input in a pleasant bordered box, a
glanceable footer (session · model · git · task), and reply/echo chrome — all from the first second
of `Start-GenAIChat`. Pleasant, calm, consistent with the theme-role system.

## Non-goals

Interrupt-a-streaming-turn (needs an async turn loop — separate future pass; no "esc to interrupt"
hint that would lie). Token-level streaming (line-buffered stays). Rich markdown italics/links
(separate backlog item). No new commands, no new env vars (existing `POWERGENAI_NOANIM` gating
inherits), no theme-role additions (reuse existing roles).

## Sub-project 1 — word-boundary wrapping (branch `feature/ccpolish-1-wordwrap`)

**Change:** `Get-GenAITuiVisualRowsForLine` breaks each visual row at the **last space at or before
the width limit** instead of slicing mid-word; a run of non-space characters longer than the full
width hard-breaks (unavoidable); the space at the break is consumed (continuation rows start
flush-left, no leading space). Exactly the same contract otherwise: same visual-row shape, segment
runs sliced to the same boundaries (styling preserved), same cache keying — so scrolling, selection,
and resize reflow inherit the fix with zero further changes.

**Also (wrap-adjacent bug):** `Add-GenAITuiLine.ps1:37` bumps scroll using the FULL frame `Width`
while the frame wraps at the (narrower) content width — under a visible sidebar, long appended lines
under-count their visual rows and the view can mis-anchor. Fix to use the same content width.

**Testing:** the splitter is pure — plain lines, segment lines (runs split across rows keep roles),
exact-width, width+1, multi-space runs, a >width unbroken token, empty text; the scroll-bump fix gets
a unit assertion. Full suite green.

## Sub-project 2 — live status line + document-touch feedback (branch `feature/ccpolish-2-status`)

**Thinking/status line (CC's `✻ Thinking… (12s)`):** a pure `Format-GenAIActivityStatus -Verb
-Seconds` → `"<sparkle> <Verb>... (<N>s)"` with `<sparkle>` = `[char]0x273B`. A pure
`Get-GenAIActivityVerb -Index` cycles a tasteful verb list (Thinking, Reasoning, Composing,
Distilling, Weaving, Pondering, Synthesizing, Brewing) — deterministic (index-based, no RNG; verb
advances every ~4s). `Start-GenAISpinner` upgrades from braille+`" thinking"` to braille + the
formatted status with live elapsed seconds (the ThreadJob already owns an 80ms cadence and the
start time; verb index derives from elapsed). Same row, same sync-output brackets, same
`POWERGENAI_NOANIM`/capability gating — visual text only.

**Document-touch lines (CC's `⏺ Update(file)`):** a pure `Format-GenAIWriteAnnounce -Path -Existed
-Lines` → `"<dot> Update(<path>) - <N> lines"` / `"<dot> Write(<path>) - <N> lines"`, `<dot>` =
`[char]0x25CF`, role `glyph-ok`. Emitted per written file (path + pre-write `Test-Path` + new-content
line count — all already in hand) at the three write sites: `Public/Invoke-GenAIApply.ps1` (~:67),
`Public/Set-GenAITask.ps1` step-apply (~:380/:395), `Private/Invoke-GenAIApplyFromInstruction.ps1`
(~:50/:59), immediately before each site's existing count summary (which stays). Read-only
presentation of writes that already happen — no governance change.

**Testing:** formatters + verb cycle pure-tested; the three announce sites asserted via the existing
mocked `/apply`-path tests (announce lines present, one per file). Spinner ThreadJob stays the
CI-untested thin layer.

## Sub-project 3 — input box, input wrap, footer, reply chrome (branch `feature/ccpolish-3-chrome`)

The big visual pass; everything through pure formatters + the frame's existing row builder.

**Multi-row wrapped input box:** the pinned input area becomes a rounded-border box
(`[char]0x256D/0x2500/0x256E/0x2502/0x2570/0x256F`, role `separator`) whose interior wraps the input
buffer at `innerW = W - 4` (the input area spans the full frame width — the sidebar splits only the
viewport band) and **grows 1→5 rows** with content (beyond 5, the current
horizontal-scroll behavior applies to the tail row — no data loss, just no further growth). Prompt
`> ` (vim `[N]/[V]` prefixes preserved) on the first interior row. Cursor row/col = simple div/mod
over `innerW` — pure math in the frame builder; the editor reducer is untouched (same Buffer/Cursor
state). The viewport height, status row, spinner row, and mouse row-mapping all derive from ONE
computed input-area height (a pure `Get-GenAITuiInputRows` helper), replacing today's hard-coded
"input = row H". Degrade: terminal height < 15 rows → classic single-row input (no box), guaranteeing
the small-screen path never regresses.

**Footer strip:** the row under the input box — dim (`notice-dim`), composed by a pure
`Format-GenAIFooter`: `session <name> · <model-short> · git <branch><dirty-dot> · task <done>/<total>`
(segments included only when they exist; ellipsis-fit to width). Data all already maintained
(session state, active model, header git span refresh, task snapshot). This is the "sessions, tasks,
git — glanceable at all times" instrumentation.

**Reply/echo chrome:** a blank line before the user echo; echo restyled `> input` → `[char]0x276F
+ ' ' + input` (role `user-echo`); the AI reply's FIRST streamed line gains a `[char]0x25CF + ' '`
prefix (role `heading`) via a first-line flag in the loop's `$appendLine` closure; a blank line after
the reply completes. Calm spacing, CC-style.

**Testing:** input-rows math, footer formatter, and the wrap interaction pure-tested; frame assembly
asserted via the existing frame tests plus new cases (box present at height ≥ 15, absent below;
footer content). Loop wiring stays the CI-untested layer. README "Using it" + CLAUDE.md TUI bullet
updated (docs ride with the sub-project, per the keep-README-current rule).

## Order & shipping

SP1 → SP2 → SP3, each independently: spec'd here, planned just-in-time (plans embed the then-current
code), built by Opus subagents with per-task review, whole-branch-reviewed, fix-waved if needed,
merged `--no-ff`, pushed, redeployed. The ledger (`.git/sdd/progress.md`) and the roadmap memory keep
the sweep resumable at any cut point.

## Governance (IL5)

Pure presentation throughout: a wrapping function, status text, announce lines for writes that
already happen, frame chrome, and a footer over existing state. **No execution, no AI calls, no new
gates, no new writes.** Ships to IL5 unchanged in posture.
