# Vim Keybindings for the Input Line — Design

**Date:** 2026-06-16
**Status:** Approved
**Goal:** Opt-in modal (vim) editing for the input line, implemented in the pure
`Step-GenAILineEditor` reducer so it is fully unit-testable and works in BOTH the TUI input row and
the classic line editor (they share the reducer). Depth: **Normal + Insert + Visual modes, count
prefixes, and f/t/F/T finds** (the user-chosen "Fuller" scope), plus operators d/c/y, single-level
undo, and a one-slot register for p/P.

## Decisions (user-approved)

- **Opt-in.** Off by default; toggled by a new `/vimode` command and the `$POWERGENAI_VIMODE`
  startup env var. When OFF, the reducer behaves byte-for-byte as today (Esc clears the line, etc.).
- **Pure reducer.** All modal logic lives in pure functions (`Step-GenAILineEditor` delegating to a
  new `Step-GenAIVimNormal`, plus a pure `Get-GenAIVimMotion` motion calculator). No console I/O;
  fully unit-tested with fake keys.
- **Single-line semantics.** Motions/edits that only make sense across lines (`j`/`k`/`gg`/`G`,
  `o`/`O`) are no-ops or omitted. Everything operates on the one input buffer.
- **Mode badge is TUI-only.** The TUI re-renders the input row each frame, so it shows `[N]`/`[V]`
  cheaply. Classic mode (the fallback line editor) keeps its one-shot prompt render — vim still works
  there, just without a live badge. Documented, deliberate.

## Constraints

- Golden rules intact: PS 7.6+, each Public file self-registers its slash command, UTF-8, no provider
  changes (this is pure input editing). The reducer stays pure (no mutation of input state).
- **Backward compatibility is mandatory.** Existing `Step-GenAILineEditor` tests call it WITHOUT
  `-VimEnabled` (defaults `$false`); they must stay green. The returned hashtable gains keys
  (`VimMode`, etc.) — additive, harmless to existing callers/tests.
- The TUI native/render layers stay CI-untested; only the pure brain is tested. Tests never touch a
  real console.

## Architecture

```
key ─▶ Step-GenAILineEditor(-VimEnabled)
          │
          ├─ VimEnabled AND VimMode∈{Normal,Visual} ─▶ Step-GenAIVimNormal ─▶ next state
          │        (uses Get-GenAIVimMotion for motion targets / operator ranges)
          └─ else (Insert, or vim off) ─▶ existing switch
                     (Esc: VimEnabled ⇒ enter Normal; else ⇒ clear line, as today)
```

State threads through `$State.Input` in the TUI and the local `$state` in classic. Both reconstruct
that hashtable after each key, so a shared factory `Get-GenAIEditorState` seeds all fields (incl. vim
defaults) at every init/reset site, and the carry-forward branches preserve the reducer's full return.

## Editor state shape (additive)

`Get-GenAIEditorState -HistoryIndex <int>` returns:

| Key | Type | Meaning |
|---|---|---|
| `Buffer` | string | the line (unchanged) |
| `Cursor` | int | cursor index (unchanged) |
| `HistoryIndex` | int | input-history cursor (unchanged) |
| `Tabbed` | bool | Tab-completion armed (unchanged) |
| `VimMode` | string | `'Insert'` (default) \| `'Normal'` \| `'Visual'` |
| `PendingOp` | string | `''` \| `'d'` \| `'c'` \| `'y'` (operator awaiting a motion) |
| `Pending` | string | `''` \| `'f'`/`'t'`/`'F'`/`'T'`/`'r'` (awaiting a target char) |
| `Count` | int | numeric prefix accumulator (0 = none) |
| `VisualAnchor` | int | selection anchor in Visual (-1 = none) |
| `Register` | string | last yanked/deleted text for p/P |
| `UndoBuffer` | string \| $null | pre-edit buffer snapshot for `u` |
| `UndoCursor` | int | cursor to restore with `u` |

A FRESH line always starts in `Insert` (you type immediately). All non-vim fields keep today's
defaults, so vim-off behavior is identical.

## 1. `Step-GenAILineEditor` changes

Add `[bool]$VimEnabled = $false`. Read the vim fields from `$State` (defaulting when absent). Then:

- **Delegate:** `if ($VimEnabled -and ($vimMode -eq 'Normal' -or $vimMode -eq 'Visual')) { return Step-GenAIVimNormal -State $State -Vk $Vk -Char $Char -History $History }`.
- **Esc (Vk 27):** when `$VimEnabled` and currently Insert → enter Normal (`$vimMode='Normal'`; move
  cursor left one, clamped `>=0`, like vim). When NOT `$VimEnabled` → today's clear-line.
- All other Insert-mode keys unchanged.
- The return ALWAYS includes the vim fields (carried/updated). Existing `Action`/`Matches` unchanged.

## 2. `Step-GenAIVimNormal` (NEW, pure) — the Normal/Visual reducer

Handles one key in Normal or Visual mode. Returns the same hashtable shape (incl. `Action`). Key
dispatch (on `$Char` for printable commands, `$Vk` for Enter/Esc/Backspace/arrows):

**Control keys**
- Enter (13) → `Action='Submit'` (submit from any mode).
- Esc (27) → Visual ⇒ back to Normal (clear anchor); Normal ⇒ clear `PendingOp`/`Pending`/`Count`
  (stay Normal).
- Backspace (8) → move cursor left one (Normal), or extend selection left (Visual).
- Left/Right/Home/End (37/39/36/35) → cursor motions (clamped to Normal max = `len-1`).
- Up/Down (38/40) → input-history recall (as today), resetting to Insert? No — stay in current mode,
  replace buffer, cursor to end (Normal clamp). (History recall is handy in any mode.)

**Pending target resolution (highest priority).** If `Pending` is set, the incoming `$Char` is the
target:
- `r<t>`: replace the char under the cursor with `t` (no-op if buffer empty); clear `Pending`.
- `f/t/F/T <t>`: compute the find via `Get-GenAIVimMotion`. If `PendingOp` is set, apply the operator
  over the motion's `[OpStart,OpEnd)`; else move the cursor to `Move`. Clear `Pending` (and
  `PendingOp`).

**Counts.** `$Char` a digit `1`-`9`, or `0` when `Count>0` → `Count = Count*10 + d` (cap, e.g. 1000).
A bare `0` with `Count==0` is the column-0 motion.

**Insert-entry (→ Insert):** `i` (cursor unchanged), `a` (cursor+1 clamped to len), `I` (first
non-blank), `A` (len), `s` (delete char under cursor, then Insert), `C` (delete `[c,len)`, Insert).
`o`/`O` → no-op (stay Normal). Each entry first stashes undo.

**Same-stay edits (Normal):** `x` (delete `Count` chars at cursor), `X` (delete `Count` chars before),
`D` (delete `[c,len)`), `p` (paste `Register` after cursor), `P` (paste before), `u` (undo: swap
buffer/cursor with the snapshot — toggles undo/redo). `~` and `.` are OUT of scope.

**Operators:** `d`/`c`/`y` set `PendingOp` (doubled — `dd`/`cc`/`yy` — operate on the whole line
`[0,len)`). With `PendingOp` set, a motion key (`w b e W B E h l 0 $ ^`) resolves the range and applies:
- `d`: copy range to `Register`, delete it, stay Normal.
- `c`: copy range to `Register`, delete it, enter Insert.
- `y`: copy range to `Register` (no delete), stay Normal, cursor to range start.
A find key after an operator sets `Pending` (resolved on the next char, as above).

**Visual mode:** `v` (from Normal) → `VimMode='Visual'`, `VisualAnchor=c`. In Visual, motions move the
cursor (selection = `[min(anchor,c), max(anchor,c)]` inclusive). Then:
- `d` or `x` → delete the inclusive selection (to `Register`), back to Normal, cursor at start.
- `c` → delete selection (to `Register`), enter Insert at start.
- `y` → copy selection to `Register`, back to Normal, cursor at start.
- `Esc` → back to Normal (no change).

Every mutating command stashes `UndoBuffer`/`UndoCursor` BEFORE mutating; `Count`/`PendingOp`/
`Pending` reset after a command completes.

## 3. `Get-GenAIVimMotion` (NEW, pure) — motion calculator

`Get-GenAIVimMotion -Buffer <string> -Cursor <int> -Motion <string> -Count <int> -Target <char>`
returns `@{ Move = <int>; OpStart = <int>; OpEnd = <int> }` where `Move` is where the cursor lands
(plain motion) and `[OpStart,OpEnd)` is the half-open range an operator affects. Word = maximal run of
`\w`; punctuation run = maximal run of non-`\w` non-space; BIGWORD = maximal run of non-space.

| Motion | Move | OpStart | OpEnd | Notes |
|---|---|---|---|---|
| `h` | max(0, c-n) | Move | c | left n |
| `l` | min(maxN, c+n) | c | min(len, c+n) | maxN = max(0,len-1) |
| `0` | 0 | 0 | c | column 0 |
| `^` | firstNonBlank | firstNonBlank | c | |
| `$` | maxN | c | len | to end (inclusive for ops) |
| `w` | min(maxN, nextWordStart·n) | c | nextWordStart·n | n words fwd |
| `W` | min(maxN, nextBigStart·n) | c | nextBigStart·n | |
| `b` | prevWordStart·n | prevWordStart·n | c | n words back |
| `B` | prevBigStart·n | prevBigStart·n | c | |
| `e` | wordEnd·n | c | wordEnd·n + 1 | inclusive |
| `E` | bigEnd·n | c | bigEnd·n + 1 | inclusive |
| `f<t>` | nthIdx | c | nthIdx + 1 | n-th `t` at >c; none ⇒ Move=c, OpEnd=c (no-op) |
| `t<t>` | nthIdx - 1 | c | nthIdx | up to before `t` |
| `F<t>` | nthIdx | nthIdx | c | n-th `t` at <c backward |
| `T<t>` | nthIdx + 1 | nthIdx + 1 | c | after `t` backward |

When a find has no match: `Move=c`, `OpStart=OpEnd=c` (operator is a no-op, cursor unmoved). The pure
helper never throws and clamps all indices to `[0,len]`.

## 4. Wiring (carry vim state through the callers)

A shared factory removes duplication and seeds vim defaults everywhere:

- **NEW `Get-GenAIEditorState -HistoryIndex <int>`** (Private, pure): returns the full state hashtable
  above with `VimMode='Insert'`.
- Replace the five literal `@{ Buffer=''; Cursor=0; HistoryIndex=…; Tabbed=$false }` constructions
  with `Get-GenAIEditorState -HistoryIndex …`:
  - `Invoke-GenAITuiLoop.ps1:28`, `Read-GenAILine.ps1:57`, `Read-GenAIPrompt.ps1:39`,
    `Update-GenAITuiState.ps1:110` and `:120` (and the `+1` at 120 — pass `…+1`).
- **Carry-forward (preserve vim fields):** in `Update-GenAITuiState` EditorKey (`:123`, `:125`) and in
  `Read-GenAILine` (the `$state = Step-…` assignment already keeps the whole return — verify it does;
  it does at `:61`), store the reducer's FULL return (it already includes the vim fields). For the TUI,
  change `:123`/`:125` from the 4-field reconstruction to carry all fields, e.g.
  `$State.Input = Get-GenAIEditorNext -From $newInput` (a tiny pure helper that copies the state fields
  minus `Action`/`Matches`), OR assign the relevant fields explicitly. The Submit reset (`:120`) and
  CopyOrClear reset (`:110`) use `Get-GenAIEditorState` (fresh Insert line).
- **Pass the flag:** add `-VimEnabled ([bool]$script:genAIVimEnabled)` to the `Step-GenAILineEditor`
  calls in `Read-GenAILine.ps1:61` and `Update-GenAITuiState.ps1:117`.

`Get-GenAIEditorNext -From <hashtable>` (NEW, Private, pure): returns a hashtable of the state fields
(Buffer..UndoCursor) from a reducer return, dropping `Action`/`Matches`. Keeps the carry-forward DRY.

## 5. Mode badge — `Get-GenAITuiFrame`

In the input-row block (after `$promptLabel` is resolved, before `$avail`), prepend a badge from
`$State.Input.VimMode`:
- `'Normal'` → `$promptLabel = '[N] ' + $promptLabel`
- `'Visual'` → `$promptLabel = '[V] ' + $promptLabel`
- otherwise (Insert/absent) → unchanged.

The downstream `$avail`/`$viewStart`/`$cursorCol` math already keys off `$promptLabel.Length`, so the
cursor stays correct. Vim-off never sets Normal/Visual, so the row is unchanged when off.

## 6. Toggle + startup — `/vimode` and `$POWERGENAI_VIMODE`

- **NEW `Public/Set-GenAIVimMode.ps1`** — `/vimode [on|off]`. Bare toggles; `on`/`off`/`true`/`false`
  set explicitly. Sets `$script:genAIVimEnabled`; prints the new state. Self-registers `/vimode`
  (Type 'Action'). Carries the same `PSUseShouldProcessForStateChangingFunctions` suppression as
  `Set-GenAICompaction` (a `Set-` verb that only flips an in-session preference — no system state) so
  the lint baseline stays at 5 findings.
- **Startup:** in `Start-GenAIChat.ps1` shared init (next to `genAICurrentConversation`), set
  `$script:genAIVimEnabled = [bool]$env:POWERGENAI_VIMODE` when the env var is a truthy string
  (`'1'`/`'true'`/`'yes'`/`'on'`, case-insensitive), else `$false`. A pure helper
  `Test-GenAITruthy -Value <string>` keeps the parse testable and reusable.

## Components

| File | Change |
|---|---|
| `Private/Get-GenAIVimMotion.ps1` | NEW — pure motion calculator (the table above) |
| `Private/Step-GenAIVimNormal.ps1` | NEW — pure Normal/Visual reducer |
| `Private/Get-GenAIEditorState.ps1` | NEW — fresh editor-state factory + `Get-GenAIEditorNext` + `Test-GenAITruthy` |
| `Private/Step-GenAILineEditor.ps1` | MOD — `-VimEnabled`; delegate to vim reducer; Esc→Normal when enabled; return vim fields |
| `Private/Update-GenAITuiState.ps1` | MOD — pass `-VimEnabled`; use the factory at resets; carry vim fields forward |
| `Private/Read-GenAILine.ps1` | MOD — pass `-VimEnabled`; use the factory |
| `Private/Read-GenAIPrompt.ps1` | MOD — use the factory |
| `Private/Invoke-GenAITuiLoop.ps1` | MOD — use the factory for the initial input state |
| `Private/Get-GenAITuiFrame.ps1` | MOD — `[N]`/`[V]` badge from `Input.VimMode` |
| `Public/Set-GenAIVimMode.ps1` | NEW — `/vimode` toggle |
| `Public/Start-GenAIChat.ps1` | MOD — init `$script:genAIVimEnabled` from `$POWERGENAI_VIMODE` |
| `tests/Private.VimMotion.Tests.ps1` | NEW — the motion calculator |
| `tests/Private.VimNormal.Tests.ps1` | NEW — the Normal/Visual reducer (modes, motions, operators, counts, finds, visual, undo, register) |
| `tests/Private.EditorState.Tests.ps1` | NEW — factory + `Get-GenAIEditorNext` + `Test-GenAITruthy` |
| `tests/Private.LineEditor.Tests.ps1` | MOD — vim-off unchanged; Esc→Normal when enabled; delegation |
| `tests/Public.VimMode.Tests.ps1` | NEW — `/vimode` toggle + registration |
| `CLAUDE.md` | MOD — note opt-in vim mode for the input line |

## Testing strategy

- **`Get-GenAIVimMotion`** (pure, exhaustive): each motion's `Move`/`OpStart`/`OpEnd` on a fixed
  buffer (`'the quick, brown fox'`): `w`/`b`/`e` across the comma (word vs punctuation runs),
  `W`/`B`/`E`, `0`/`^`/`$`, `h`/`l` with counts, `f`/`t`/`F`/`T` hit + miss + count, clamping at the
  ends. Never throws.
- **`Step-GenAIVimNormal`** (pure): Esc Insert→Normal cursor-left; `i/a/I/A` enter Insert at the right
  index; `x`/`X`/`D`; `dd`/`cc`/`yy`; `dw`/`de`/`d$`/`c w`/`yw` ranges + register; `p`/`P` paste; counts
  (`3l`, `2x`, `d2w`); finds (`f,`, `dt x`); Visual (`v` + `l`*n + `d`/`y`/`c`); `u` undo/redo toggle;
  Enter→Submit from Normal. Pure (no input mutation).
- **`Step-GenAILineEditor`**: with `-VimEnabled:$false` every existing test passes unchanged; with
  `-VimEnabled` and Insert, Esc → `VimMode='Normal'` + cursor left; a Normal-mode key delegates
  (e.g. `x` deletes). 
- **Factory/helpers:** `Get-GenAIEditorState` has all keys with `VimMode='Insert'`;
  `Get-GenAIEditorNext` drops `Action`/`Matches`; `Test-GenAITruthy` on `1/true/yes/on/On` → true,
  `0/false/''/null/maybe` → false.
- **`/vimode`:** bare toggles, `on`/`off` set explicitly, registered; `$script:genAIVimEnabled`
  updates.
- Full suite green; lint at the 5-warning/0-error baseline. No console, no network.

## Out of scope

- `.` repeat, named registers, `;`/`,` find-repeat, `j`/`k`/`gg`/`G`/`o`/`O` (multi-line), `:` ex
  commands, search `/`?`, marks, macros, `>`/`<` indent, multi-level undo tree, a header VIM badge
  (the input-row `[N]`/`[V]` badge is the signal), and a live mode badge in classic mode.

## Acceptance criteria

1. Full CI green; lint at the 5-warning/0-error baseline.
2. Vim OFF (default): `Step-GenAILineEditor` behavior is byte-for-byte identical to today (all existing
   line-editor tests pass without modification).
3. `Get-GenAIVimMotion` is unit-proven for every motion (Move + operator range), including counts,
   f/t/F/T hit/miss, and end-clamping; never throws.
4. `Step-GenAIVimNormal` is unit-proven for: mode transitions (Insert↔Normal↔Visual), insert-entry
   keys, x/X/D/s/C, operators d/c/y over motions + doubled (dd/cc/yy), counts, finds (incl. operator
   + find), Visual d/c/y/x, p/P register, single-level undo toggle, and Enter→Submit.
5. Both call sites pass `-VimEnabled`; all init/reset sites use `Get-GenAIEditorState`; the TUI carries
   vim fields across keystrokes (Normal state survives between keys).
6. The TUI input row shows `[N]`/`[V]` in Normal/Visual and the normal prompt in Insert; the cursor
   column stays correct with the badge present.
7. `/vimode` toggles (bare + on/off) and is registered; `$POWERGENAI_VIMODE` enables it at startup via
   `Test-GenAITruthy`.
8. CLAUDE.md notes the opt-in vim input mode.
