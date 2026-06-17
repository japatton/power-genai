function Get-GenAITitleMessages {
    <#
    .SYNOPSIS
        Builds the request that asks the fast model for a short conversation title.
    .DESCRIPTION
        Pure. Returns an OpenAI-style messages array: a system instruction to produce a 3-6 word
        lowercase, filename-friendly title, plus a single user message holding a role-tagged
        transcript of the FIRST few turns (the opening exchange names the conversation). Each turn's
        content is truncated so a long first message cannot blow the budget.
    .PARAMETER History
        The conversation turns (@{ role; content }); only the first six are used.
    .EXAMPLE
        Get-GenAITitleMessages -History $script:genAIChatHistory
    .NOTES
        PowerShell 7.6+. Private (not exported). Pure.
    #>
    [Diagnostics.CodeAnalysis.SuppressMessageAttribute('PSUseSingularNouns', '', Justification = 'Returns an OpenAI-style messages array; the plural matches the collection it builds.')]
    [CmdletBinding()]
    param($History = @())

    $instruction = "You name conversations. Read the start of a conversation and reply with a short, descriptive title of 3 to 6 words capturing its topic, suitable as a filename. Use lowercase words separated by spaces or hyphens. Output ONLY the title - no quotes, no punctuation beyond spaces and hyphens, no preamble."

    $turns = @($History)
    if ($turns.Count -gt 6) { $turns = $turns[0..5] }
    $parts = [System.Collections.Generic.List[string]]::new()
    foreach ($m in $turns) {
        $c = [string]$m.content
        if ($c.Length -gt 400) { $c = $c.Substring(0, 400) }
        $parts.Add(("[" + $m.role + "] " + $c))
    }
    $transcript = $parts -join "`n"

    return @(
        @{ role = 'system'; content = $instruction },
        @{ role = 'user'; content = ("Give a title for this conversation:`n`n" + $transcript) }
    )
}

function ConvertTo-GenAITitleToken {
    <#
    .SYNOPSIS
        Sanitizes a model-produced title into a safe lowercase filename token.
    .DESCRIPTION
        Pure. Takes the first non-blank line, strips wrapping quotes/backticks and a leading markdown
        marker, lowercases, hyphenates whitespace, drops anything outside [a-z0-9._-], collapses
        repeated separators, trims them, and caps the length. Returns '' when nothing usable remains
        (the caller then falls back to a timestamp).
    .PARAMETER Text
        The raw model output.
    .EXAMPLE
        ConvertTo-GenAITitleToken -Text 'Firewall RDP Investigation'   # -> firewall-rdp-investigation
    .NOTES
        PowerShell 7.6+. Private (not exported). Pure.
    #>
    [CmdletBinding()]
    param([string]$Text = '')

    if ([string]::IsNullOrWhiteSpace($Text)) { return '' }

    $line = ''
    foreach ($l in ($Text -split "`r?`n")) {
        if (-not [string]::IsNullOrWhiteSpace($l)) { $line = $l.Trim(); break }
    }
    if ([string]::IsNullOrWhiteSpace($line)) { return '' }

    $line = $line.Trim('"', "'", '`', ' ')
    $line = $line -replace '^#+\s*', ''
    $line = $line.ToLowerInvariant()
    $line = $line -replace '\s+', '-'
    $line = $line -replace '[^a-z0-9._-]', ''
    $line = $line -replace '[-_.]{2,}', '-'
    $line = $line.Trim('-', '_', '.')

    if ($line.Length -gt 48) {
        $line = $line.Substring(0, 48)
        $cut = $line.LastIndexOf('-')
        if ($cut -ge 20) { $line = $line.Substring(0, $cut) }
        $line = $line.Trim('-', '_', '.')
    }

    # Reserved DOS device names (con, nul, com1..9, lpt1..9, ...) are unsafe as filenames on
    # Windows - reject so the caller falls back to a timestamp.
    if ($line -match '^(con|prn|aux|nul|com[1-9]|lpt[1-9])$') { return '' }

    return $line
}

function Get-GenAIAutoTitle {
    <#
    .SYNOPSIS
        Generates a filename token for a conversation via the fast model (timestamp fallback caller).
    .DESCRIPTION
        Returns a sanitized title token for the given history, or '' on any failure (so the caller
        falls back to a timestamp). History shorter than two turns returns '' without a call.
        Provider-agnostic (Invoke-GenAIBuildCall + Get-GenAIFastModel); spinner-gated in the TUI,
        mirroring /compact. Never throws.
    .PARAMETER History
        The conversation turns (@{ role; content }).
    .EXAMPLE
        $token = Get-GenAIAutoTitle -History $script:genAIChatHistory
    .NOTES
        PowerShell 7.6+. Private (not exported).
    #>
    [CmdletBinding()]
    param($History = @())

    $turns = @($History)
    if ($turns.Count -lt 2) { return '' }

    $messages = Get-GenAITitleMessages -History $turns

    $spinner = $null
    if ($script:genAITuiActive -and $script:genAITuiState) {
        $spinner = Start-GenAISpinner -Row ([int]$script:genAITuiState.Height - 1) -Col 3
    }
    $raw = $null
    try {
        $raw = Invoke-GenAIBuildCall -Messages $messages -Model (Get-GenAIFastModel) -Temperature 0.3 -MaxTokens 40
    } catch {
        return ''
    } finally {
        if ($spinner) { Stop-GenAISpinner -Job $spinner -Row ([int]$script:genAITuiState.Height - 1) -Col 3; $spinner = $null }
    }

    return (ConvertTo-GenAITitleToken -Text ([string]$raw))
}
