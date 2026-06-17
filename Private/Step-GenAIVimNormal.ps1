function Step-GenAIVimNormal {
    <#
    .SYNOPSIS
        Pure Normal/Visual-mode reducer for vim input editing: applies one key, returns the next state.
    .DESCRIPTION
        Handles a keystroke when the line editor is in vim Normal or Visual mode. Supports motions
        (h l 0 ^ $ w W b B e E and f/t/F/T finds via Get-GenAIVimMotion), counts, operators d/c/y over
        motions and doubled (dd/cc/yy), insert-entry (i a I A s C), same-stay edits (x X D), the p/P
        register, a single-level undo/redo toggle (u), and Visual mode (v + d/c/y/x). A control key
        cancels a pending r/f/t/F/T. Enter submits. Returns the
        same hashtable shape as Step-GenAILineEditor (with VimMode and the vim fields). Pure: never
        mutates the input State.
    .PARAMETER State
        The editor state (see Get-GenAIEditorState).
    .PARAMETER Vk
        Virtual key code (Enter/Esc/Backspace/arrows handled specially).
    .PARAMETER Char
        The key's character (vim commands dispatch on this).
    .PARAMETER History
        Session input history for Up/Down recall.
    .NOTES
        PowerShell 7.6+. Private (not exported). Pure.
    #>
    [CmdletBinding()]
    param(
        [Parameter(Mandatory = $true)][hashtable]$State,
        [int]$Vk,
        $Char,
        [string[]]$History = @()
    )

    $buffer   = [string]$State.Buffer
    $cursor   = [int]$State.Cursor
    $histIdx  = [int]$State.HistoryIndex
    $mode     = if ([string]$State.VimMode) { [string]$State.VimMode } else { 'Normal' }
    $op       = [string]$State.PendingOp
    $pending  = [string]$State.Pending
    $count    = [int]$State.Count
    $anchor   = if ($null -ne $State.VisualAnchor) { [int]$State.VisualAnchor } else { -1 }
    $register = [string]$State.Register
    $undoBuf  = $State.UndoBuffer
    $undoCur  = [int]$State.UndoCursor
    $action   = 'Continue'

    $ch       = if ($null -ne $Char) { [string]$Char } else { '' }
    $len      = $buffer.Length
    $maxN     = [Math]::Max(0, $len - 1)
    $effCount = [Math]::Max(1, $count)

    $emit = {
        @{ Buffer = $buffer; Cursor = $cursor; HistoryIndex = $histIdx; Tabbed = $false
           VimMode = $mode; PendingOp = $op; Pending = $pending; Count = $count
           VisualAnchor = $anchor; Register = $register; UndoBuffer = $undoBuf; UndoCursor = $undoCur
           Action = $action; Matches = @() }
    }

    # Apply an operator over a half-open range [s, e). Returns the new buffer/cursor/mode + register.
    $applyRange = {
        param($opName, $s, $e)
        $a = [Math]::Max(0, [Math]::Min([int]$s, $len))
        $b = [Math]::Max(0, [Math]::Min([int]$e, $len))
        if ($b -lt $a) { $tmp = $a; $a = $b; $b = $tmp }
        $reg = if ($b -gt $a) { $buffer.Substring($a, $b - $a) } else { '' }
        $nb = $buffer; $ncur = $cursor; $nmode = 'Normal'
        if ($opName -eq 'd' -or $opName -eq 'c') {
            $nb = $buffer.Substring(0, $a) + $buffer.Substring($b)
            $ncur = $a
            if ($opName -eq 'c') { $nmode = 'Insert' }
        } elseif ($opName -eq 'y') {
            $ncur = $a
        }
        if ($nmode -eq 'Normal') { $ncur = [Math]::Min($ncur, [Math]::Max(0, $nb.Length - 1)) }
        return @{ Buffer = $nb; Cursor = $ncur; Mode = $nmode; Reg = $reg }
    }

    # ----- 1. Pending target (find char or 'r' replace) -----
    if ($pending) {
        # A control / non-printable key cancels a pending find or replace (vim: r<Esc>, f<Esc> are
        # no-ops). This MUST run before section 2 so a pending key never swallows Enter/Esc or injects
        # a control character into the buffer.
        $isPrintable = ($ch.Length -ge 1 -and [int]$ch[0] -ge 32 -and [int]$ch[0] -ne 127)
        if (-not $isPrintable) {
            $pending = ''; $op = ''; $count = 0
            return (& $emit)
        }
        if ($pending -eq 'r') {
            if ($len -gt 0 -and $cursor -lt $len) {
                $undoBuf = $buffer; $undoCur = $cursor
                $buffer = $buffer.Substring(0, $cursor) + $ch[0] + $buffer.Substring($cursor + 1)
            }
            $pending = ''; $count = 0
            return (& $emit)
        }
        # f/t/F/T target
        $m = Get-GenAIVimMotion -Buffer $buffer -Cursor $cursor -Motion $pending -Count $effCount -Target $ch
        if ($op -and $mode -eq 'Normal') {
            $undoBuf = $buffer; $undoCur = $cursor
            $r = & $applyRange $op $m.OpStart $m.OpEnd
            $buffer = $r.Buffer; $cursor = $r.Cursor; $mode = $r.Mode; $register = $r.Reg
        } else {
            $cursor = [Math]::Max(0, [Math]::Min([int]$m.Move, $maxN))
        }
        $pending = ''; $op = ''; $count = 0
        return (& $emit)
    }

    # ----- 2. Control keys -----
    if ($Vk -eq 13) { $action = 'Submit'; return (& $emit) }
    if ($Vk -eq 27) {
        if ($mode -eq 'Visual') { $mode = 'Normal'; $anchor = -1 }
        else { $op = ''; $pending = ''; $count = 0 }
        return (& $emit)
    }
    if ($Vk -eq 8 -or $Vk -eq 37) { $cursor = [Math]::Max(0, $cursor - 1); return (& $emit) }     # Backspace/Left
    if ($Vk -eq 39) { $cursor = [Math]::Min($maxN, $cursor + 1); return (& $emit) }                # Right
    if ($Vk -eq 36) { $cursor = 0; return (& $emit) }                                              # Home
    if ($Vk -eq 35) { $cursor = $maxN; return (& $emit) }                                          # End
    if ($Vk -eq 38) {                                                                              # Up history
        if ($History.Count -gt 0 -and $histIdx -gt 0) { $histIdx--; $buffer = [string]$History[$histIdx]; $cursor = [Math]::Max(0, $buffer.Length - 1) }
        return (& $emit)
    }
    if ($Vk -eq 40) {                                                                              # Down history
        if ($histIdx -lt $History.Count) {
            $histIdx++
            if ($histIdx -ge $History.Count) { $histIdx = $History.Count; $buffer = ''; $cursor = 0 }
            else { $buffer = [string]$History[$histIdx]; $cursor = [Math]::Max(0, $buffer.Length - 1) }
        }
        return (& $emit)
    }

    if ($ch.Length -lt 1) { return (& $emit) }   # other non-printable key: ignore

    # ----- 3. Counts -----
    if ($ch -match '^[0-9]$' -and -not ($ch -eq '0' -and $count -eq 0)) {
        $count = [Math]::Min(100000, $count * 10 + [int]$ch)
        return (& $emit)
    }

    # ----- 4. Visual-mode immediate operators -----
    if ($mode -eq 'Visual' -and ($ch -eq 'd' -or $ch -eq 'c' -or $ch -eq 'y' -or $ch -eq 'x')) {
        $s = [Math]::Min($anchor, $cursor); $e = [Math]::Max($anchor, $cursor)
        $undoBuf = $buffer; $undoCur = $cursor
        $opName = if ($ch -eq 'x') { 'd' } elseif ($ch -eq 'c') { 'c' } elseif ($ch -eq 'y') { 'y' } else { 'd' }
        $r = & $applyRange $opName $s ($e + 1)
        $buffer = $r.Buffer; $cursor = $r.Cursor; $mode = $r.Mode; $register = $r.Reg
        $anchor = -1; $op = ''; $count = 0
        return (& $emit)
    }

    # ----- 5. Printable command -----
    switch -CaseSensitive ($ch) {
        { $_ -in 'h','l','0','^','$','w','W','b','B','e','E' } {
            $m = Get-GenAIVimMotion -Buffer $buffer -Cursor $cursor -Motion $ch -Count $effCount
            if ($op -and $mode -eq 'Normal') {
                $undoBuf = $buffer; $undoCur = $cursor
                $r = & $applyRange $op $m.OpStart $m.OpEnd
                $buffer = $r.Buffer; $cursor = $r.Cursor; $mode = $r.Mode; $register = $r.Reg
            } else {
                $cursor = [Math]::Max(0, [Math]::Min([int]$m.Move, $maxN))
            }
            $op = ''; $count = 0
        }
        { $_ -in 'f','t','F','T' } { $pending = $ch; return (& $emit) }      # keep op + count
        'd' {
            if ($op -eq 'd') { $undoBuf = $buffer; $undoCur = $cursor; $r = & $applyRange 'd' 0 $len; $buffer = $r.Buffer; $cursor = $r.Cursor; $register = $r.Reg; $op = ''; $count = 0 }
            else { $op = 'd'; return (& $emit) }
        }
        'c' {
            if ($op -eq 'c') { $undoBuf = $buffer; $undoCur = $cursor; $r = & $applyRange 'c' 0 $len; $buffer = $r.Buffer; $cursor = $r.Cursor; $mode = $r.Mode; $register = $r.Reg; $op = ''; $count = 0 }
            else { $op = 'c'; return (& $emit) }
        }
        'y' {
            if ($op -eq 'y') { $r = & $applyRange 'y' 0 $len; $cursor = $r.Cursor; $register = $r.Reg; $op = ''; $count = 0 }
            else { $op = 'y'; return (& $emit) }
        }
        'i' { $undoBuf = $buffer; $undoCur = $cursor; $mode = 'Insert'; $op = ''; $count = 0 }
        'a' { $undoBuf = $buffer; $undoCur = $cursor; $cursor = [Math]::Min($len, $cursor + 1); $mode = 'Insert'; $op = ''; $count = 0 }
        'I' { $undoBuf = $buffer; $undoCur = $cursor; $cursor = (Get-GenAIVimMotion -Buffer $buffer -Cursor $cursor -Motion '^' -Count 1).Move; $mode = 'Insert'; $op = ''; $count = 0 }
        'A' { $undoBuf = $buffer; $undoCur = $cursor; $cursor = $len; $mode = 'Insert'; $op = ''; $count = 0 }
        's' {
            $undoBuf = $buffer; $undoCur = $cursor
            if ($len -gt 0 -and $cursor -lt $len) { $register = [string]$buffer[$cursor]; $buffer = $buffer.Substring(0, $cursor) + $buffer.Substring($cursor + 1) }
            $mode = 'Insert'; $op = ''; $count = 0
        }
        'C' { $undoBuf = $buffer; $undoCur = $cursor; $register = $buffer.Substring($cursor); $buffer = $buffer.Substring(0, $cursor); $mode = 'Insert'; $op = ''; $count = 0 }
        'D' {
            $undoBuf = $buffer; $undoCur = $cursor; $register = $buffer.Substring($cursor); $buffer = $buffer.Substring(0, $cursor)
            $cursor = [Math]::Min($cursor, [Math]::Max(0, $buffer.Length - 1)); $op = ''; $count = 0
        }
        'x' {
            if ($len -gt 0 -and $cursor -lt $len) {
                $undoBuf = $buffer; $undoCur = $cursor
                $e = [Math]::Min($len, $cursor + $effCount); $register = $buffer.Substring($cursor, $e - $cursor)
                $buffer = $buffer.Substring(0, $cursor) + $buffer.Substring($e)
                $cursor = [Math]::Min($cursor, [Math]::Max(0, $buffer.Length - 1))
            }
            $op = ''; $count = 0
        }
        'X' {
            if ($cursor -gt 0) {
                $undoBuf = $buffer; $undoCur = $cursor
                $s = [Math]::Max(0, $cursor - $effCount); $register = $buffer.Substring($s, $cursor - $s)
                $buffer = $buffer.Substring(0, $s) + $buffer.Substring($cursor); $cursor = $s
            }
            $op = ''; $count = 0
        }
        'r' { $pending = 'r'; return (& $emit) }
        'p' {
            if ($register.Length -gt 0) {
                $undoBuf = $buffer; $undoCur = $cursor
                $pos = if ($len -eq 0) { 0 } else { [Math]::Min($len, $cursor + 1) }
                $buffer = $buffer.Substring(0, $pos) + $register + $buffer.Substring($pos)
                $cursor = $pos + $register.Length - 1
            }
            $op = ''; $count = 0
        }
        'P' {
            if ($register.Length -gt 0) {
                $undoBuf = $buffer; $undoCur = $cursor
                $buffer = $buffer.Substring(0, $cursor) + $register + $buffer.Substring($cursor)
                $cursor = $cursor + $register.Length - 1
            }
            $op = ''; $count = 0
        }
        'u' {
            if ($null -ne $undoBuf) {
                $tmpB = $buffer; $tmpC = $cursor
                $buffer = [string]$undoBuf; $cursor = [Math]::Min([int]$undoCur, [Math]::Max(0, $buffer.Length - 1))
                $undoBuf = $tmpB; $undoCur = $tmpC
            }
            $op = ''; $count = 0
        }
        'v' { if ($mode -eq 'Normal') { $mode = 'Visual'; $anchor = $cursor }; $op = ''; $count = 0 }
        default { $op = ''; $pending = ''; $count = 0 }   # unknown key: clear pending bits
    }

    return (& $emit)
}
