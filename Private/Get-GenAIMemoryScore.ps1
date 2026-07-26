function Get-GenAIMemoryScore {
    <#
    .SYNOPSIS
        Scores one memory record's relevance to the current turn.
    .DESCRIPTION
        Pure helper (no I/O). score = SUM over matched distinct words of (fieldWeight * sourceWeight):

          fieldWeight   triggers 3 | name + description 2 | body 1
          sourceWeight  last user message 2 | last assistant reply 1

        Two rules prevent the score from being gamed by a fact's own wording:
        - A word scores ONCE, at its highest-weighted field. A word in both triggers and body scores
          3, not 4 - otherwise a fact that repeats its trigger words in its body would outrank a more
          relevant one, and the score would reward verbosity.
        - A word present in BOTH sources takes the user weight (2), not the sum.

        The assistant reply is weighted at half deliberately: it lets a short follow-up ("and the
        lint?") still carry context, without letting a fact the model mentioned once keep
        re-recalling itself indefinitely.
    .PARAMETER Memory
        A memory record (Name, Description, Triggers, Body).
    .PARAMETER UserTokens
        Tokens from the last user message (Get-GenAIMemoryTokenSet output).
    .PARAMETER AssistantTokens
        Tokens from the last assistant reply.
    .EXAMPLE
        Get-GenAIMemoryScore -Memory $m -UserTokens $u -AssistantTokens $a
    .NOTES
        PowerShell 7.6+. Private (not exported). Pure: same input -> same result.
    #>
    [CmdletBinding()]
    [OutputType([int])]
    param(
        [Parameter(Mandatory = $true)][hashtable]$Memory,
        [AllowEmptyCollection()][string[]]$UserTokens = @(),
        [AllowEmptyCollection()][string[]]$AssistantTokens = @()
    )

    # Highest field weight per word, so a word is counted once at its best field.
    $weightOf = @{}
    $addField = {
        param($text, $w)
        foreach ($tok in @(Get-GenAIMemoryTokenSet -Text ([string]$text))) {
            if (-not $weightOf.ContainsKey($tok) -or $weightOf[$tok] -lt $w) { $weightOf[$tok] = $w }
        }
    }
    & $addField (@($Memory.Triggers) -join ' ') 3
    & $addField ((([string]$Memory.Name) + ' ' + ([string]$Memory.Description))) 2
    & $addField ([string]$Memory.Body) 1

    $user = [System.Collections.Generic.HashSet[string]]::new([string[]]@($UserTokens))
    $assistant = [System.Collections.Generic.HashSet[string]]::new([string[]]@($AssistantTokens))

    $score = 0
    foreach ($kv in $weightOf.GetEnumerator()) {
        # User presence wins outright; never sum the two sources for one word.
        $sourceWeight = if ($user.Contains($kv.Key)) { 2 } elseif ($assistant.Contains($kv.Key)) { 1 } else { 0 }
        if ($sourceWeight -gt 0) { $score += ($kv.Value * $sourceWeight) }
    }
    return [int]$score
}
