# Paste handling for the TUI input row.
#
# The console delivers a paste as a burst of ordinary key events - one per character, with each line
# break arriving as a plain Enter. Read one at a time that is indistinguishable from typing, so a
# three-line paste was sent as three separate messages (the first submitted, the rest typed into a
# running turn), and every pasted character cost a full state update and repaint.
#
# The one thing that does distinguish a paste: its events are ALREADY WAITING when the first one is
# read. Nobody types four characters between two polls of the input queue. So when an event is read
# and more are queued behind it, the whole burst is drained at once and a run of text keys in it is
# collapsed into a single 'Paste' event that inserts the text - line breaks included - in one step.
#
# A paste never sends. Its trailing line break is dropped and the human presses Enter, the same
# contract bracketed paste gives a modern shell. That matters here beyond convenience: the input row
# feeds `!`, which executes what it is given.
#
# Everything in this file is pure or takes its reader as a parameter, so it is unit-tested with fake
# event streams. What it CANNOT prove is how a real console delivers a paste (flags, chunking) - the
# native reader is CI-untested and needs a real Windows console. POWERGENAI_NO_PASTE switches the
# whole mechanism off and restores one-event-at-a-time reading.

function Get-GenAITuiTextKey {
    <#
    .SYNOPSIS
        The text a raw key event types, or $null when it is not a text key.
    .DESCRIPTION
        Pure. A text key is a key-DOWN that would put a character in the buffer: a printable
        character, a plain Enter (as "`n"), or a Tab (as four spaces - a literal tab has no stable
        width in the input box). Ctrl or Alt alone makes it a chord, not text; Ctrl+Alt TOGETHER is
        AltGr, which does type a character on many layouts. Shift+Enter is the newline CHORD and is
        deliberately not text here - it is mapped on its own by Convert-GenAITuiEvent.
    .PARAMETER RawEvent
        A raw event hashtable from Read-GenAITuiEvent.
    .EXAMPLE
        Get-GenAITuiTextKey -RawEvent @{ Kind = 'Key'; KeyDown = $true; VirtualKey = 65; Char = [char]'a' }
    .NOTES
        PowerShell 7.6+. Private (not exported). Pure.
    #>
    [CmdletBinding()]
    param([Parameter(Mandatory = $true)][hashtable]$RawEvent)

    if ([string]$RawEvent.Kind -ne 'Key' -or -not $RawEvent.KeyDown) { return $null }
    $ctrl = [bool]$RawEvent.Ctrl
    $alt = [bool]$RawEvent.Alt
    if ($ctrl -ne $alt) { return $null }   # exactly one of them: a chord
    $vk = [int]$RawEvent.VirtualKey
    if ($vk -eq 13) {
        if ([bool]$RawEvent.Shift -or $ctrl) { return $null }
        return "`n"
    }
    if ($vk -eq 9) { return '    ' }
    $ch = [string]$RawEvent.Char
    if ($ch.Length -lt 1) { return $null }
    $code = [int][char]$ch[0]
    if ($code -lt 32 -or $code -eq 127) { return $null }
    return [string]$ch[0]
}

function Test-GenAITuiPasteTransparent {
    <#
    .SYNOPSIS
        True for an event that may sit inside a paste without being part of its text.
    .DESCRIPTION
        Pure. Key-UP events, bare modifier presses (a console may wrap a pasted capital in
        Shift down/up) and mouse movement. They neither add text nor end the run.
    .PARAMETER RawEvent
        A raw event hashtable.
    .EXAMPLE
        Test-GenAITuiPasteTransparent -RawEvent @{ Kind = 'Key'; KeyDown = $false; VirtualKey = 65 }
    .NOTES
        PowerShell 7.6+. Private (not exported). Pure.
    #>
    [CmdletBinding()]
    param([Parameter(Mandatory = $true)][hashtable]$RawEvent)

    $kind = [string]$RawEvent.Kind
    if ($kind -eq 'Key') {
        if (-not $RawEvent.KeyDown) { return $true }
        $vk = [int]$RawEvent.VirtualKey
        return ($vk -in @(16, 17, 18) -or ($vk -ge 160 -and $vk -le 165))
    }
    if ($kind -eq 'Mouse') { return ([bool]$RawEvent.Moved -and [int]$RawEvent.WheelDelta -eq 0) }
    return $false
}

function Read-GenAITuiEventBurst {
    <#
    .SYNOPSIS
        Given one event already read, drains every event waiting behind it.
    .DESCRIPTION
        Polls the reader with a zero timeout until the queue is empty. If what has been gathered
        already looks like a paste (-MinChars text keys), an empty queue gets one short blocking
        wait (-TailWaitMs) before giving up, because a large paste can arrive in chunks and a line
        break at a chunk boundary must not be mistaken for the end. That extension continues only on
        KEY events, so mouse movement cannot keep a burst open indefinitely. Bounded by -MaxEvents.
    .PARAMETER First
        The event already read.
    .PARAMETER ReadEvent
        Scriptblock taking a timeout in milliseconds and returning one raw event or $null.
    .PARAMETER TailWaitMs
        How long to wait for a paste to continue once the queue is empty. 0 disables the wait.
    .PARAMETER MinChars
        Text keys needed before a burst is treated as a paste.
    .PARAMETER MaxEvents
        Upper bound on events gathered in one burst.
    .EXAMPLE
        Read-GenAITuiEventBurst -First $ev -ReadEvent { param($ms) Read-GenAITuiEvent -TimeoutMs $ms }
    .NOTES
        PowerShell 7.6+. Private (not exported). Pure given its reader.
    #>
    [CmdletBinding()]
    param(
        [Parameter(Mandatory = $true)][hashtable]$First,
        [Parameter(Mandatory = $true)][scriptblock]$ReadEvent,
        [int]$TailWaitMs = 30,
        [int]$MinChars = 4,
        [int]$MaxEvents = 8192
    )

    $events = [System.Collections.Generic.List[hashtable]]::new()
    $events.Add($First)
    $textKeys = if ($null -ne (Get-GenAITuiTextKey -RawEvent $First)) { 1 } else { 0 }
    while ($events.Count -lt $MaxEvents) {
        $next = & $ReadEvent 0
        $waited = $false
        if ($null -eq $next -and $textKeys -ge $MinChars -and $TailWaitMs -gt 0) {
            $next = & $ReadEvent $TailWaitMs
            $waited = $true
        }
        if ($null -eq $next) { break }
        $events.Add($next)
        if ($null -ne (Get-GenAITuiTextKey -RawEvent $next)) { $textKeys++ }
        if ($waited -and [string]$next.Kind -ne 'Key') { break }
    }
    return @($events)
}

function ConvertTo-GenAITuiPasteEvent {
    <#
    .SYNOPSIS
        Collapses each run of text keys in a burst into one 'Paste' event.
    .DESCRIPTION
        Pure. Walks the burst in order. A run is consecutive text keys, with transparent events
        (key-ups, bare modifiers, mouse movement) allowed between them. A run of at least -MinChars
        text keys becomes @{ Kind = 'Paste'; Text = ... } with its trailing line breaks removed, so
        a paste never sends itself; transparent events it swallowed mid-run are dropped, and any
        that trailed it are kept after it. A shorter run is passed through untouched - that is
        ordinary typing, and its Enter must still submit.
    .PARAMETER Events
        The raw events of one burst, in arrival order.
    .PARAMETER MinChars
        Text keys needed for a run to count as a paste.
    .EXAMPLE
        ConvertTo-GenAITuiPasteEvent -Events $burst
    .NOTES
        PowerShell 7.6+. Private (not exported). Pure.
    #>
    [CmdletBinding()]
    param(
        [Parameter(Mandatory = $true)][AllowEmptyCollection()][hashtable[]]$Events,
        [int]$MinChars = 4
    )

    $out = [System.Collections.Generic.List[hashtable]]::new()
    $run = [System.Collections.Generic.List[hashtable]]::new()        # every event of the open run
    $trail = [System.Collections.Generic.List[hashtable]]::new()      # transparent events since its last text key
    $text = [System.Text.StringBuilder]::new()
    $count = 0

    $flush = {
        param([bool]$IsPaste)
        if ($IsPaste) {
            $out.Add(@{ Kind = 'Paste'; Text = $text.ToString().TrimEnd("`n") })
            foreach ($t in $trail) { $out.Add($t) }
        } else {
            foreach ($r in $run) { $out.Add($r) }
        }
        $run.Clear(); $trail.Clear(); [void]$text.Clear()
    }

    foreach ($ev in $Events) {
        $typed = Get-GenAITuiTextKey -RawEvent $ev
        if ($null -ne $typed) {
            [void]$text.Append($typed)
            $count++
            $run.Add($ev)
            $trail.Clear()
            continue
        }
        if ($run.Count -gt 0 -and (Test-GenAITuiPasteTransparent -RawEvent $ev)) {
            $run.Add($ev)
            $trail.Add($ev)
            continue
        }
        if ($run.Count -gt 0) { & $flush ($count -ge $MinChars); $count = 0 }
        $out.Add($ev)
    }
    if ($run.Count -gt 0) { & $flush ($count -ge $MinChars) }
    return @($out)
}

function Expand-GenAITuiPasteBurst {
    <#
    .SYNOPSIS
        Turns one freshly read event into (possibly) a collapsed burst: returns the event to process
        now and queues the rest.
    .DESCRIPTION
        The seam the TUI loop calls. Drains the burst behind -First, collapses pastes, enqueues
        everything after the first resulting event onto -Queue (the loop's PendingEvents, which it
        already replays in order) and returns the first. NEVER throws: on any failure it returns
        -First unchanged, so a problem here degrades to the old one-event-at-a-time behaviour
        instead of taking the input loop down.
    .PARAMETER First
        The event just read from the console.
    .PARAMETER Queue
        The loop's pending-event queue.
    .PARAMETER ReadEvent
        Scriptblock taking a timeout in milliseconds and returning one raw event or $null.
    .EXAMPLE
        $ev = Expand-GenAITuiPasteBurst -First $ev -Queue $state.PendingEvents -ReadEvent { param($ms) Read-GenAITuiEvent -TimeoutMs $ms }
    .NOTES
        PowerShell 7.6+. Private (not exported).
    #>
    [CmdletBinding()]
    param(
        [Parameter(Mandatory = $true)][hashtable]$First,
        [Parameter(Mandatory = $true)][AllowNull()]$Queue,
        [Parameter(Mandatory = $true)][scriptblock]$ReadEvent
    )

    try {
        if ($null -eq $Queue) { return $First }
        $burst = @(Read-GenAITuiEventBurst -First $First -ReadEvent $ReadEvent)
        if ($burst.Count -le 1) { return $First }
        $collapsed = @(ConvertTo-GenAITuiPasteEvent -Events $burst)
        if ($collapsed.Count -eq 0) { return $First }
        for ($i = 1; $i -lt $collapsed.Count; $i++) { $Queue.Enqueue($collapsed[$i]) }
        return $collapsed[0]
    } catch {
        Write-Verbose ('paste burst handling failed; falling back to single events: ' + $_.Exception.Message)
        return $First
    }
}

function ConvertTo-GenAITuiInsertText {
    <#
    .SYNOPSIS
        Normalises text about to be inserted into the input buffer.
    .DESCRIPTION
        Pure. Line endings become "`n", tabs become four spaces, and every other control character
        is removed - a pasted escape sequence must not reach the terminal through the input row.
        Text longer than -MaxChars is cut there and Truncated is set, so one accidental paste of a
        huge file cannot stall the editor (use /attach for that).
    .PARAMETER Text
        The text to insert.
    .PARAMETER MaxChars
        Maximum length kept.
    .EXAMPLE
        (ConvertTo-GenAITuiInsertText -Text "a`r`nb").Text
    .NOTES
        PowerShell 7.6+. Private (not exported). Pure.
    #>
    [CmdletBinding()]
    param([AllowEmptyString()][AllowNull()][string]$Text, [int]$MaxChars = 200000)

    if ([string]::IsNullOrEmpty($Text)) { return @{ Text = ''; Truncated = $false } }
    $t = $Text.Replace("`r`n", "`n").Replace("`r", "`n").Replace("`t", '    ')
    $t = [regex]::Replace($t, '[\x00-\x09\x0B-\x1F\x7F]', '')
    $truncated = $false
    if ($t.Length -gt $MaxChars) { $t = $t.Substring(0, $MaxChars); $truncated = $true }
    return @{ Text = $t; Truncated = $truncated }
}

function Get-GenAITuiEchoLine {
    <#
    .SYNOPSIS
        The scrollback lines that echo a submitted input, one per line of a multi-line message.
    .DESCRIPTION
        Pure. The first line carries the prompt glyph; continuation lines are indented to sit under
        its text. The scrollback takes one logical line per entry, so a message with line breaks
        must be split here rather than handed over whole.
    .PARAMETER Text
        The submitted input.
    .EXAMPLE
        Get-GenAITuiEchoLine -Text "first`nsecond"
    .NOTES
        PowerShell 7.6+. Private (not exported). Pure.
    #>
    [CmdletBinding()]
    param([AllowEmptyString()][string]$Text = '')

    $glyph = [string][char]0x276F
    $parts = @(($Text -replace "`r`n", "`n") -split "`n")
    $lines = [System.Collections.Generic.List[string]]::new()
    for ($i = 0; $i -lt $parts.Count; $i++) {
        if ($i -eq 0) { $lines.Add($glyph + ' ' + $parts[$i]) } else { $lines.Add('  ' + $parts[$i]) }
    }
    return @($lines)
}
