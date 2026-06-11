$script:GenAITuiNativeSource = @'
using System;
using System.Runtime.InteropServices;

namespace PowerGenAI {
    public class TuiEvent {
        public string Kind; public bool KeyDown; public int VirtualKey; public char Char;
        public bool Ctrl; public bool Shift; public bool Alt;
        public int MouseX; public int MouseY; public int MouseButton; public int WheelDelta; public bool Moved;
        public int Width; public int Height;
    }

    public static class TuiNative {
        const int STD_INPUT_HANDLE = -10;

        [DllImport("kernel32.dll", SetLastError = true)] static extern IntPtr GetStdHandle(int nStdHandle);
        [DllImport("kernel32.dll", SetLastError = true)] static extern bool GetConsoleMode(IntPtr hConsole, out uint lpMode);
        [DllImport("kernel32.dll", SetLastError = true)] static extern bool SetConsoleMode(IntPtr hConsole, uint dwMode);
        [DllImport("kernel32.dll", SetLastError = true)] static extern uint WaitForSingleObject(IntPtr hHandle, uint dwMilliseconds);
        [DllImport("kernel32.dll", CharSet = CharSet.Unicode, SetLastError = true)]
        static extern bool ReadConsoleInputW(IntPtr hConsoleInput, [Out] INPUT_RECORD[] lpBuffer, uint nLength, out uint lpNumberOfEventsRead);

        [StructLayout(LayoutKind.Sequential)] struct COORD { public short X; public short Y; }

        [StructLayout(LayoutKind.Sequential, CharSet = CharSet.Unicode)]
        struct KEY_EVENT_RECORD {
            public int bKeyDown; public ushort wRepeatCount; public ushort wVirtualKeyCode;
            public ushort wVirtualScanCode; public char UnicodeChar; public uint dwControlKeyState;
        }

        [StructLayout(LayoutKind.Sequential)]
        struct MOUSE_EVENT_RECORD {
            public COORD dwMousePosition; public uint dwButtonState; public uint dwControlKeyState; public uint dwEventFlags;
        }

        [StructLayout(LayoutKind.Sequential)] struct WINDOW_BUFFER_SIZE_RECORD { public COORD dwSize; }

        [StructLayout(LayoutKind.Explicit, CharSet = CharSet.Unicode)]
        struct INPUT_RECORD {
            [FieldOffset(0)] public ushort EventType;
            [FieldOffset(4)] public KEY_EVENT_RECORD KeyEvent;
            [FieldOffset(4)] public MOUSE_EVENT_RECORD MouseEvent;
            [FieldOffset(4)] public WINDOW_BUFFER_SIZE_RECORD SizeEvent;
        }

        static uint savedMode; static bool initialized;

        public static bool Initialize() {
            IntPtr h = GetStdHandle(STD_INPUT_HANDLE);
            if (h == IntPtr.Zero || h == new IntPtr(-1)) return false;
            if (!GetConsoleMode(h, out savedMode)) return false;
            uint m = savedMode;
            m |= 0x0010u | 0x0008u | 0x0080u;
            m &= ~(0x0040u | 0x0001u | 0x0002u | 0x0004u);
            if (!SetConsoleMode(h, m)) return false;
            initialized = true;
            return true;
        }

        public static void Restore() {
            if (initialized) {
                SetConsoleMode(GetStdHandle(STD_INPUT_HANDLE), savedMode);
                initialized = false;
            }
        }

        public static TuiEvent ReadEvent(int timeoutMs) {
            IntPtr h = GetStdHandle(STD_INPUT_HANDLE);
            if (WaitForSingleObject(h, (uint)timeoutMs) != 0) return null;
            var buf = new INPUT_RECORD[1];
            uint read;
            if (!ReadConsoleInputW(h, buf, 1, out read) || read == 0) return null;
            var r = buf[0];
            var ev = new TuiEvent();
            const uint CTRL = 0x0008u | 0x0004u; const uint SHIFT = 0x0010u; const uint ALT = 0x0002u | 0x0001u;
            switch (r.EventType) {
                case 0x0001:
                    ev.Kind = "Key";
                    ev.KeyDown = r.KeyEvent.bKeyDown != 0;
                    ev.VirtualKey = r.KeyEvent.wVirtualKeyCode;
                    ev.Char = r.KeyEvent.UnicodeChar;
                    ev.Ctrl = (r.KeyEvent.dwControlKeyState & CTRL) != 0;
                    ev.Shift = (r.KeyEvent.dwControlKeyState & SHIFT) != 0;
                    ev.Alt = (r.KeyEvent.dwControlKeyState & ALT) != 0;
                    return ev;
                case 0x0002:
                    ev.Kind = "Mouse";
                    ev.MouseX = r.MouseEvent.dwMousePosition.X;
                    ev.MouseY = r.MouseEvent.dwMousePosition.Y;
                    ev.Moved = (r.MouseEvent.dwEventFlags & 0x0001u) != 0;
                    if ((r.MouseEvent.dwEventFlags & 0x0004u) != 0) {
                        ev.WheelDelta = (short)(r.MouseEvent.dwButtonState >> 16);
                    }
                    ev.MouseButton = ((r.MouseEvent.dwButtonState & 0x1u) != 0) ? 1 : 0;
                    return ev;
                case 0x0004:
                    ev.Kind = "Resize";
                    ev.Width = r.SizeEvent.dwSize.X;
                    ev.Height = r.SizeEvent.dwSize.Y;
                    return ev;
                default:
                    return null;
            }
        }
    }
}
'@

function Initialize-GenAITuiType {
    <#
    .SYNOPSIS
        Compiles (once per session) the embedded TuiNative C# console-input interop type.
    .DESCRIPTION
        Add-Types the Win32 wrapper (GetStdHandle/Get+SetConsoleMode/ReadConsoleInputW/
        WaitForSingleObject) exposing PowerGenAI.TuiNative. Safe to call repeatedly. Compilation
        does not touch the console, so this IS exercised in CI as a smoke test; the runtime
        methods are not.
    .EXAMPLE
        if (Initialize-GenAITuiType) { '<type available>' }
    .NOTES
        PowerShell 7.6+. Private (not exported).
    #>
    [CmdletBinding()]
    param()
    if (-not ('PowerGenAI.TuiNative' -as [type])) {
        try { Add-Type -TypeDefinition $script:GenAITuiNativeSource -Language CSharp } catch {
            Write-Verbose ("TuiNative compile failed: " + $_.Exception.Message)
        }
    }
    return ($null -ne ('PowerGenAI.TuiNative' -as [type]))
}

function Initialize-GenAITuiInput {
    <#
    .SYNOPSIS
        Switches the console input into TUI mode (mouse + window events, raw keys).
    .DESCRIPTION
        Compiles the native type if needed, then captures the original console input mode and
        applies the TUI mode (mouse/window/extended on; quick-edit/processed/line/echo off).
        Returns $true on success. ALWAYS pair with Restore-GenAITuiInput.
    .EXAMPLE
        if (Initialize-GenAITuiInput) { '<tui input live>' }
    .NOTES
        PowerShell 7.6+. Private (not exported). CI-untested (real console required).
    #>
    [CmdletBinding()]
    param()
    if (-not (Initialize-GenAITuiType)) { return $false }
    try { return [PowerGenAI.TuiNative]::Initialize() } catch { return $false }
}

function Read-GenAITuiEvent {
    <#
    .SYNOPSIS
        Reads one console input event (key/mouse/resize) as a plain hashtable, or $null on timeout.
    .PARAMETER TimeoutMs
        Wait budget in milliseconds (default 50).
    .EXAMPLE
        $ev = Read-GenAITuiEvent -TimeoutMs 50
    .NOTES
        PowerShell 7.6+. Private (not exported). CI-untested (real console required).
    #>
    [CmdletBinding()]
    param([int]$TimeoutMs = 50)
    $e = [PowerGenAI.TuiNative]::ReadEvent($TimeoutMs)
    if ($null -eq $e) { return $null }
    return @{
        Kind = $e.Kind; KeyDown = $e.KeyDown; VirtualKey = $e.VirtualKey; Char = $e.Char
        Ctrl = $e.Ctrl; Shift = $e.Shift; Alt = $e.Alt
        MouseX = $e.MouseX; MouseY = $e.MouseY; MouseButton = $e.MouseButton
        WheelDelta = $e.WheelDelta; Moved = $e.Moved
        Width = $e.Width; Height = $e.Height
    }
}

function Restore-GenAITuiInput {
    <#
    .SYNOPSIS
        Restores the console input mode captured by Initialize-GenAITuiInput. Idempotent.
    .EXAMPLE
        Restore-GenAITuiInput
    .NOTES
        PowerShell 7.6+. Private (not exported). Failing to call this breaks the user's shell
        (QuickEdit/Ctrl+C), so the lifecycle wraps it in finally.
    #>
    [CmdletBinding()]
    param()
    try { if ('PowerGenAI.TuiNative' -as [type]) { [PowerGenAI.TuiNative]::Restore() } } catch {
        Write-Verbose ("TuiNative restore failed: " + $_.Exception.Message)
    }
}
