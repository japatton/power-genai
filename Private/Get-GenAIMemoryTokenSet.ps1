function Get-GenAIMemoryTokenSet {
    <#
    .SYNOPSIS
        Tokenizes text into deduped lowercase content words for memory scoring.
    .DESCRIPTION
        Pure helper (no I/O). Lowercases, splits on any run of non-letter/non-digit characters
        (Unicode-aware, so accented, Cyrillic and CJK characters survive), drops a small English
        stopword list, drops single-character tokens except digits, and dedupes.

        This is deliberately the SINGLE tokenizer used on both sides of recall: the turn text when
        scoring, and the fact text when /remember derives triggers (Get-GenAIMemoryTriggerWord). If
        the two used different rules, an auto-derived trigger could be unmatchable by the scorer -
        a silent failure with no visible cause.

        Known limitation: word-splitting does not segment scripts that do not delimit words with
        spaces (e.g. Chinese), so such text yields one long token and recall is weak for it.
    .PARAMETER Text
        Arbitrary text (a chat message, or a fact body).
    .EXAMPLE
        Get-GenAIMemoryTokenSet -Text 'the build needs Pester 5'   # -> build, needs, pester, 5
    .NOTES
        PowerShell 7.6+. Private (not exported). Pure: same input -> same result.
    #>
    [CmdletBinding()]
    [OutputType([string[]])]
    param([Parameter(Mandatory = $true)][AllowEmptyString()][string]$Text)

    if ([string]::IsNullOrWhiteSpace($Text)) { return @() }

    # Small, deliberately English stopword list. Not exhaustive - just enough that scores are driven
    # by content words rather than grammar. Kept inline (not a data file) so it ships with the module.
    $stop = @(
        'a','an','and','are','as','at','be','been','but','by','can','did','do','does','for','from',
        'had','has','have','how','i','if','in','into','is','it','its','me','my','no','not','of','on',
        'or','our','so','than','that','the','their','them','then','there','these','they','this','to',
        'was','we','were','what','when','where','which','who','why','will','with','you','your'
    )

    $words = [System.Collections.Generic.List[string]]::new()
    $seen = [System.Collections.Generic.HashSet[string]]::new()
    foreach ($raw in ($Text.ToLowerInvariant() -split '[^\p{L}\p{N}]+')) {
        if ([string]::IsNullOrWhiteSpace($raw)) { continue }
        if ($stop -contains $raw) { continue }
        # A lone letter carries no signal; a lone digit can (a version number).
        if ($raw.Length -lt 2 -and $raw -notmatch '^\p{N}$') { continue }
        if ($seen.Add($raw)) { $words.Add($raw) }
    }
    return @($words)
}
