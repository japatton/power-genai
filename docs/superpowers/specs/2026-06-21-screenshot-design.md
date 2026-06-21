# /screenshot — Design

**Date:** 2026-06-21
**Status:** Approved (brainstorm). Next: implementation plan (writing-plans).

## Problem

PowerGenAI has no way to capture the screen for documentation/evidence. The user wants a
`/screenshot` command that grabs the primary monitor and saves it, mirroring how `/export`
writes a transcript.

## Goals

- `/screenshot [path|clip]` captures the **primary monitor** and saves a PNG.
- Save target mirrors `/export`: default into the active session's working directory (or
  `%APPDATA%\PowerGenAI\screenshots` when no session), accept an optional explicit/relative path,
  and support `clip` to copy the image to the clipboard instead of a file.
- Works in both the TUI and classic line mode (it captures the OS screen, independent of our UI).
- Graceful failure (single status line, never throws), consistent with `/export`.

## Non-goals

- Multi-monitor / full virtual-desktop capture (decided: primary monitor only).
- Region selection, window-only capture, capture delay/timer, annotations, or image formats other
  than PNG.
- Per-monitor DPI-awareness engineering (use the conventional `PrimaryScreen.Bounds`; revisit only
  if a real high-DPI capture is wrong).
- Cross-platform capture (Windows-only, consistent with the module's COM/battery features).

## Decisions (resolved in brainstorm)

1. **Capture area:** primary monitor only.
2. **Save target:** mirror `/export` — session working dir / `%APPDATA%\PowerGenAI\screenshots`
   default, optional path arg, `clip` copies the image to the clipboard.

## Architecture

Three private units (one pure brain + two glue) plus one public orchestrator that self-registers
the slash command.

### `Private/Get-GenAIScreenshotTarget.ps1` — pure (fully unit-tested)

Resolves where a screenshot goes from the raw argument. No IO.

```
Get-GenAIScreenshotTarget -Arg <string> -SessionDir <string> -Timestamp <string>
  -> @{ Mode = 'File' | 'Clip'; Path = <string|null> }
```

Rules (arg is trimmed and de-quoted by the caller before passing in; matching is case-insensitive):
- `Arg -eq 'clip'`            -> `@{ Mode = 'Clip';  Path = $null }`
- `Arg` empty/whitespace      -> `@{ Mode = 'File'; Path = <baseDir>\shot-<Timestamp>.png }`
  where `<baseDir>` = `$SessionDir` if non-empty, else `Join-Path $env:APPDATA 'PowerGenAI\screenshots'`
- `Arg` is a **relative** path and `$SessionDir` is non-empty -> `@{ Mode = 'File'; Path = Join-Path $SessionDir $Arg }`
- `Arg` is a **rooted** path (or relative with no session) -> `@{ Mode = 'File'; Path = $Arg }`

(Mirrors the path logic in `Export-GenAIConversation`; uses `[System.IO.Path]::IsPathRooted`.)

### `Private/Save-GenAIScreenBitmap.ps1` — glue (CI-untested)

Captures the primary screen to a PNG file.

```
Save-GenAIScreenBitmap -Path <string>   # throws on failure; caller catches
```

- `Add-Type -AssemblyName System.Drawing, System.Windows.Forms` (idempotent).
- `$b = [System.Windows.Forms.Screen]::PrimaryScreen.Bounds`
- `$bmp = [System.Drawing.Bitmap]::new($b.Width, $b.Height)`;
  `$g = [System.Drawing.Graphics]::FromImage($bmp)`;
  `$g.CopyFromScreen($b.Location, [System.Drawing.Point]::Empty, $b.Size)`
- `$bmp.Save($Path, [System.Drawing.Imaging.ImageFormat]::Png)`
- Dispose `$g` and `$bmp` in `finally`.

### `Private/Copy-GenAIScreenToClipboard.ps1` — glue (CI-untested)

Captures the primary screen and puts the image on the clipboard. `[Windows.Forms.Clipboard]::SetImage`
requires an STA thread; pwsh is MTA, so the SetImage call runs on a short-lived STA thread.

```
Copy-GenAIScreenToClipboard   # throws on failure; caller catches
```

- Capture the `Bitmap` as above.
- Create a `[System.Threading.Thread]` whose body calls
  `[System.Windows.Forms.Clipboard]::SetImage($bmp)`, `SetApartmentState('STA')`, `Start()`, `Join()`.
- Dispose the bitmap after `Join()`. Surface any in-thread error to the caller.

### `Public/Save-GenAIScreenshot.ps1` — orchestration

```
Save-GenAIScreenshot -CommandInput <string>
```

- `$arg = ([string]$CommandInput).Trim().Trim('"')`
- `$sessionDir = [string]$script:genAISessionWorkingDir`
- `$ts = Get-Date -Format 'yyyyMMdd-HHmmss'`
- `$target = Get-GenAIScreenshotTarget -Arg $arg -SessionDir $sessionDir -Timestamp $ts`
- **Clip mode:** `try { Copy-GenAIScreenToClipboard; <green> "* Screenshot copied to the clipboard." }`
  `catch { <red> "* Screenshot failed: $_" }`
- **File mode:** ensure `Split-Path $target.Path -Parent` exists (`New-Item -ItemType Directory -Force`);
  `try { Save-GenAIScreenBitmap -Path $target.Path; <green> "* Screenshot saved to $($target.Path)" }`
  `catch { <red> "* Screenshot failed: $_" }`
- Output via `Write-Host` with leading/trailing blank lines, matching `/export` (the TUI recovers
  colored command output via its InformationRecord path).

### Slash registration (bottom of the Public file)

```
Register-GenAISlashCommand -Name 'screenshot' `
  -Description 'Capture the primary screen to PNG (/screenshot [path|clip])' `
  -Type 'Action' -Action { param($CommandInput) Save-GenAIScreenshot -CommandInput $CommandInput }
```

## Data flow

`/screenshot arg`
  -> `Save-GenAIScreenshot` (trim arg, read `$script:genAISessionWorkingDir`, build timestamp)
  -> `Get-GenAIScreenshotTarget` (pure: Mode + Path)
  -> File: ensure dir, `Save-GenAIScreenBitmap` ; Clip: `Copy-GenAIScreenToClipboard`
  -> green success / red failure status line.

## Error handling

- Non-Windows or assembly load failure, capture failure, clipboard/STA failure, unwritable path:
  each caught in the orchestrator -> one red `* Screenshot failed: <reason>` line, no throw.
- Empty/garbage arg never throws: the pure resolver always returns a usable File target.

## Testing

- `tests/Private.ScreenshotTarget.Tests.ps1` (pure, `InModuleScope`): `clip` -> Clip; empty -> File
  under session dir; empty + no session -> File under `%APPDATA%\PowerGenAI\screenshots`; relative +
  session -> joined under session; rooted -> as-is; filename matches `shot-<timestamp>.png`.
- `tests/Public.Screenshot.Tests.ps1` (`InModuleScope`, glue mocked): Clip mode calls
  `Copy-GenAIScreenToClipboard` and not `Save-GenAIScreenBitmap`; File mode calls
  `Save-GenAIScreenBitmap` with the resolved path and creates the parent dir; a thrown glue error
  produces the red failure line and does not rethrow; success prints the green line. Never performs
  a real screen grab.
- Capture/clipboard glue (`Save-GenAIScreenBitmap`, `Copy-GenAIScreenToClipboard`) is intentionally
  untested (GUI/host dependent), like `Convert-PDFtoMD` and `Invoke-LatencyTest`; verified by an
  on-screen eyeball.

## Deploy boundary (IL5)

All four files are `Public/` + `Private/` -> ship to IL5. `docs/` and `tests/` are dev-only.

## Out of scope / future

Multi-monitor/virtual-desktop capture, window/region capture, capture delay, non-PNG formats,
DPI-aware capture, cross-platform support.
