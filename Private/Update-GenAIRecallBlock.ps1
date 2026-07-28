function Update-GenAIRecallBlock {
    <#
    .SYNOPSIS
        Computes this turn's recalled-memory block into module state.
    .DESCRIPTION
        Scores the cached memory store against the turn text, formats the chosen bodies, and stores
        the result in $script:GenAIRecalledBlock (the string Get-GenAISystemPrompt injects) plus
        $script:GenAIRecalledNames (what the TUI notice reports).

        Called ONCE per turn, before the system prompt is composed. Using module state rather than a
        parameter is deliberate: Invoke-GenAIClaudeTurn is called from inside Invoke-GenAIChatTurn and
        composes its OWN system prompt, so a parameter would have to be threaded through both call
        sites - and any future caller that forgot would silently lose recall on that provider.

        Also consumes $script:genAIRecallForced (set by /recall) exactly once, matching /attach's
        one-shot semantics.

        This is the seam where the 6000-character cap is made honest. Select-GenAIRecalledMemory's
        -CapChars budgets BODY characters; Format-GenAIRecalledMemory's -CapChars caps the whole
        RENDERED block (header + a heading per fact + bodies). Handing both the same 6000 double-counts
        the structure, and the last fact the body budget admitted comes back truncated mid-fact with a
        "[... truncated for length]" marker - which is precisely what Select promises never happens to
        a scored fact. So the structural cost is computed from real values
        (Get-GenAIRecalledMemoryOverhead: the header length plus the K longest names in the store) and
        reserved out of Select's budget. 6000 remains the true, final cap on the rendered block.
    .PARAMETER UserText
        The user's message for this turn.
    .PARAMETER AssistantText
        The previous assistant reply, scored at half weight.
    .PARAMETER Root
        Override for the memory store base dir (tests pass a TestDrive path). Only reaches the
        recall-statistics loader, which READS the sidecar once per root; production passes nothing.
    .EXAMPLE
        Update-GenAIRecallBlock -UserText $userInput -AssistantText $lastReply
    .NOTES
        PowerShell 7.6+. Private (not exported). Mutates module state. The only I/O it can cause is
        the recall-statistics loader's one cached READ of the sidecar - it never writes a memory
        file and never commits, which is the sub-project's central invariant.
    #>
    [Diagnostics.CodeAnalysis.SuppressMessageAttribute('PSUseShouldProcessForStateChangingFunctions', '', Justification = 'Populates in-memory module state for the current turn; no system state changes.')]
    [CmdletBinding()]
    param(
        [AllowEmptyString()][string]$UserText = '',
        [AllowEmptyString()][string]$AssistantText = '',
        [string]$Root
    )

    $forced = @($script:genAIRecallForced)
    $script:genAIRecallForced = @()          # one-shot, like /attach

    # The hard, final cap on the RENDERED block, and the fact count both sides must agree on.
    $capChars = 6000
    $k = 3
    $reserve = Get-GenAIRecalledMemoryOverhead -Memories @($script:GenAIMemory) -K $k
    # Degrade, never switch off: a CapChars of <= 0 makes Select return NOTHING, so pathologically long
    # names would silently disable recall entirely. Cap the reservation at half the budget; Format's own
    # truncation machinery still enforces the hard cap in that (unreachable in practice) case.
    $maxReserve = [int]($capChars / 2)
    if ($reserve -gt $maxReserve) { $reserve = $maxReserve }
    $bodyCap = $capChars - $reserve

    $chosen = @(Select-GenAIRecalledMemory -Memories @($script:GenAIMemory) `
        -UserText $UserText -AssistantText $AssistantText -Force $forced -K $k -CapChars $bodyCap)

    $script:GenAIRecalledNames = @($chosen | ForEach-Object { [string]$_.Name })
    # Statistics are keyed by scope AND name, not name: the same name can live in global, in this
    # workspace, and in another workspace, and those are different facts whose staleness must be
    # judged separately. The key comes from Get-GenAIMemoryStatKey - the same function
    # Format-GenAIMemoryStaleness looks up with - because a producer and a consumer spelling one key
    # two ways would silently never match. No write happens here: see Update-GenAIMemoryRecallStat.
    Update-GenAIMemoryRecallStat -Root $Root -Key @($chosen | ForEach-Object {
            Get-GenAIMemoryStatKey -Memory $_
        })
    $script:GenAIRecalledBlock = Format-GenAIRecalledMemory -Recalled $chosen `
        -AllMemories @($script:GenAIMemory) -CapChars $capChars
}
