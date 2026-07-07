function Test-GenAITuiInterrupt {
    <#
    .SYNOPSIS
        Non-blocking poll for an Esc keypress mid-turn, preserving type-ahead.
    .DESCRIPTION
        Drains the native console event queue without blocking and reports whether the user pressed
        Esc to interrupt the in-flight streaming turn. Called between stream reads on the main thread
        (the TUI's own reader is state-free and safe to call from any point).

        When the TUI is inactive ($script:genAITuiState is $null) it returns $false WITHOUT touching
        the reader at all. Otherwise it reads Read-GenAITuiEvent -TimeoutMs 0 (a non-blocking poll)
        repeatedly until the queue is empty ($null) or an Esc is seen. An Esc - a 'Key' event with
        KeyDown set and VirtualKey 27 - returns $true immediately; draining stops there, so any events
        the user queued after the Esc stay in the OS console buffer for the next pump cycle.

        EVERY other event drained (keys, mouse, resize, and a non-KeyDown vk27) is enqueued onto
        $script:genAITuiState.PendingEvents so type-ahead typed during the stream replays into the
        editor after the turn ends. The queue is created lazily if the state hashtable lacks it.
    .OUTPUTS
        [bool] - $true when Esc was pressed, else $false.
    .EXAMPLE
        $stop = Test-GenAITuiInterrupt
    .NOTES
        PowerShell 7.6+. Private (not exported). Pairs with the loop's PendingEvents-first event pump.
    #>
    [CmdletBinding()]
    [OutputType([bool])]
    param()

    $state = $script:genAITuiState
    if ($null -eq $state) { return $false }

    if ($null -eq $state.PendingEvents) {
        $state.PendingEvents = [System.Collections.Generic.Queue[object]]::new()
    }

    while ($true) {
        $ev = Read-GenAITuiEvent -TimeoutMs 0
        if ($null -eq $ev) { return $false }
        if ($ev.Kind -eq 'Key' -and [bool]$ev.KeyDown -and [int]$ev.VirtualKey -eq 27) {
            return $true
        }
        $state.PendingEvents.Enqueue($ev)
    }
}
