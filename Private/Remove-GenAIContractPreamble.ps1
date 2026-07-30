function Remove-GenAIContractPreamble {
    <#
    .SYNOPSIS
        Strips bare echoed contract-metadata lines (COMMAND:/DESCRIPTION:/COMMANDTYPE:/TESTHINT:)
        from a generated feature body, without touching identical text inside a string literal.
    .DESCRIPTION
        /buildfeature's contract asks the model for four metadata fields and a code body. Models
        sometimes echo a field back as a bare line inside the code block. That is pure drift, and
        deleting the line is the right repair.

        The obvious implementation - a `(?im)^\s*(COMMAND|...)\s*:.*` replace - is wrong, and wrong
        in the worst way: `^` in multiline mode matches at EVERY line start, including lines inside
        a here-string. A feature that prints a usage banner containing

            Command: showhelp

        had that line silently removed. The body still parsed, so no issue and no warning was
        raised, and the feature shipped printing the wrong text. A validator that silently corrupts
        valid input is worse than one that misses a problem.

        Contract drift can only appear as a bare line at the STATEMENT level, never inside a string.
        So this tokenizes the body and only strips a line when no string, here-string or comment
        token covers it. Everything else is left byte-for-byte.

        Returns the body with drift lines removed. If the body cannot be tokenized, it is returned
        UNCHANGED: refusing to guess is the safe failure here, and the caller's own parse check will
        report the syntax error with a better message than a mangled body would produce.
    .PARAMETER Body
        The extracted code body, newlines already normalised to "`n".
    .EXAMPLE
        $clean = Remove-GenAIContractPreamble -Body $rawBody
    .NOTES
        PowerShell 7.6+. Private (not exported). Pure: no I/O, no execution.
    #>
    [CmdletBinding()]
    param([Parameter(Mandatory = $true)][AllowEmptyString()][string]$Body)

    if ([string]::IsNullOrWhiteSpace($Body)) { return $Body }

    $tokens = $null; $errors = $null
    [void][System.Management.Automation.Language.Parser]::ParseInput($Body, [ref]$tokens, [ref]$errors)
    if (-not $tokens) { return $Body }

    # Line numbers covered by a string, here-string or comment token. A here-string spans many
    # lines, so every line it covers is protected, not just the one it starts on.
    $protected = [System.Collections.Generic.HashSet[int]]::new()
    foreach ($t in $tokens) {
        $isLiteral = $t.Kind -in @('StringLiteral', 'StringExpandable', 'HereStringLiteral', 'HereStringExpandable') -or
                     ($t.Kind -eq 'Comment')
        if (-not $isLiteral) { continue }
        for ($ln = $t.Extent.StartLineNumber; $ln -le $t.Extent.EndLineNumber; $ln++) { [void]$protected.Add($ln) }
    }

    $lines = $Body -split "`n"
    $kept  = [System.Collections.Generic.List[string]]::new()
    for ($i = 0; $i -lt $lines.Count; $i++) {
        $lineNo = $i + 1
        $isDrift = $lines[$i] -imatch '^\s*(COMMAND|DESCRIPTION|COMMANDTYPE|TESTHINT)\s*:'
        if ($isDrift -and -not $protected.Contains($lineNo)) { continue }
        $kept.Add($lines[$i])
    }
    return (($kept -join "`n").Trim())
}
