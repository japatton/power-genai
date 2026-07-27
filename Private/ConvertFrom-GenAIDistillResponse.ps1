function ConvertFrom-GenAIDistillResponse {
    <#
    .SYNOPSIS
        Parses and validates the fast model's candidate-memory envelope.
    .DESCRIPTION
        Pure helper (no I/O). Strips an optional code fence, parses the JSON, and validates each
        candidate. Returns @{ Candidates; Error } and NEVER throws - a malformed envelope yields zero
        candidates plus an Error string, so the caller audits an error rather than writing a partial.

        Validation is deliberately strict, because these values become a file on disk and then text in
        every later prompt:
        - 'type' must be user|project|feedback|reference; an invalid candidate is dropped, not coerced.
        - 'name' is re-derived through ConvertTo-GenAISessionSafeName and lowercased, so a model cannot
          choose a path-hostile name ('../escape') or a degenerate one.
        - A 'source' field in the envelope is DISCARDED, never read. Provenance is set by the store
          layer, so a model cannot label its own output as human-authored.
        - At most -MaxCandidates are returned, bounding a model that ignores the instruction.
    .PARAMETER Text
        The model's raw reply.
    .PARAMETER MaxCandidates
        Maximum candidates to return (default 5).
    .EXAMPLE
        $r = ConvertFrom-GenAIDistillResponse -Text $reply
    .NOTES
        PowerShell 7.6+. Private (not exported). Pure: same input -> same result.
    #>
    [CmdletBinding()]
    param(
        [Parameter(Mandatory = $true)][AllowEmptyString()][string]$Text,
        [int]$MaxCandidates = 5
    )

    $out = @{ Candidates = @(); Error = '' }
    $t = ([string]$Text).Trim()
    if ([string]::IsNullOrWhiteSpace($t)) { $out.Error = 'Empty distillation response.'; return $out }
    if ($t -match '(?s)^```[a-zA-Z]*\s*(.*?)\s*```$') { $t = $Matches[1].Trim() }

    try { $obj = $t | ConvertFrom-Json } catch {
        $out.Error = "Distillation response is not valid JSON: $($_.Exception.Message)"
        return $out
    }
    if ($null -eq $obj.candidates) { $out.Error = "Distillation response has no 'candidates' array."; return $out }
    # Valid JSON is not a valid ENVELOPE. {"candidates":"text"} or {"candidates":{}} would enumerate
    # as a single non-candidate and yield zero valid items with an EMPTY Error - so the caller would
    # report "nothing worth remembering" and audit nothing, when in fact the model returned garbage.
    # The spec's failure table requires malformed -> audited error, so a non-list rejects here.
    if ($obj.candidates -isnot [System.Collections.IList]) {
        $out.Error = "Distillation response 'candidates' is not an array."
        return $out
    }

    $valid = [System.Collections.Generic.List[object]]::new()
    foreach ($c in @($obj.candidates)) {
        if ($valid.Count -ge $MaxCandidates) { break }
        $type = ([string]$c.type).Trim().ToLowerInvariant()
        if ($type -notin @('user', 'project', 'feedback', 'reference')) { continue }
        $body = ([string]$c.body).Trim()
        if ([string]::IsNullOrWhiteSpace($body)) { continue }
        $rawName = ([string]$c.name).Trim()
        if ([string]::IsNullOrWhiteSpace($rawName)) { continue }
        # A name with no letter or digit ('!!!', '###', '...', '-') sanitizes to an empty string and
        # ConvertTo-GenAISessionSafeName falls back to the literal 'session' - so EVERY degenerate
        # candidate would land on the same session.md slug, overwriting each other and any real fact
        # that happens to be named 'session'. Drop it instead. This is the same \p{L}\p{N} guard
        # New-GenAIMemory applies to human input, deliberately the same alphabet the sanitizer keeps:
        # a name written in Cyrillic, CJK or accented Latin names itself in its own script and passes.
        if ($rawName -notmatch '[\p{L}\p{N}]') { continue }
        $name = (ConvertTo-GenAISessionSafeName -Name $rawName).ToLowerInvariant()
        # NOTE: any $c.source is intentionally not read here - see .DESCRIPTION.
        $valid.Add(@{
            Name        = $name
            Description = ([string]$c.description).Trim()
            Type        = $type
            Body        = $body
            Triggers    = @(@($c.triggers) | ForEach-Object { ([string]$_).Trim().ToLowerInvariant() } | Where-Object { $_ })
        })
    }
    $out.Candidates = @($valid)
    return $out
}
