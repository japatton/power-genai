function Get-GenAIScriptAnalyzerIssues {
    <#
    .SYNOPSIS
        Runs PSScriptAnalyzer over an assembled /buildfeature file and turns Error-severity
        findings into actionable validation issues.
    .DESCRIPTION
        Closes the "dead on its first statement" gap found by a 33-generation battery against a
        local ollama server: 7 of 20 generations passed Test-GenAIFeatureBody's hand-rolled AST
        checks while being functionally broken. The worst case was
            $host = $CommandInput.Trim()
        which throws "Cannot overwrite variable Host because it is read-only or constant." at
        runtime. The existing unassigned-variable gate does not catch it because $host IS assigned
        before use - the bug is that the NAME is reserved, not that it is unassigned.
        PSScriptAnalyzer's PSAvoidAssignmentToAutomaticVariable rule (Error severity) catches this
        directly, so this function is a thin, defensive wrapper that feeds its Error-severity
        output back into the same Issues list the retry loop already reads.

        STATIC ONLY: Invoke-ScriptAnalyzer parses $Code: it never executes it. This preserves
        /buildfeature's central governance guarantee that generated code is never run before a
        human approves and saves it. Do not change this to shell out or eval anything.

        ERROR SEVERITY ONLY, BY DESIGN:
          - build.ps1's own Lint task sets the precedent: it "fails only on Error severity".
          - Generated features legitimately use Write-Host everywhere, which PSScriptAnalyzer
            flags as a Warning (PSAvoidUsingWriteHost). Treating Warnings as issues would fail
            nearly every generation the tool produces, defeating the point of validation.

        SEVERITY FILTERING IS DONE BY HAND, NOT VIA -Severity:
        PSScriptAnalyzer 1.25's `-Severity` parameter does not reliably filter results when
        combined with `-ScriptDefinition` (verified empirically: a script with only a
        Warning-severity finding still returns that finding when `-Severity Error` is passed to
        Invoke-ScriptAnalyzer -ScriptDefinition; the same filter behaves correctly with -Path).
        Relying on the parameter here would silently let Warnings through as if they were Errors.
        Instead, this function calls Invoke-ScriptAnalyzer unfiltered and inspects each result's
        own .Severity property itself, which IS reliable in both modes.

        GRACEFUL DEGRADATION (required, never optional): PSScriptAnalyzer is a dev/CI-only
        dependency (see build.ps1's Bootstrap task) and is excluded from the IL5 deploy subset
        (only PowerGenAI.psd1/.psm1, Public\, Private\, Skills\, Roles\ ship there). This function
        must never become a hard dependency of /buildfeature:
          - Test-GenAIScriptAnalyzerAvailable is checked first; when PSScriptAnalyzer is not
            installed, this returns an empty array immediately, before calling anything.
          - The analysis call is wrapped in try/catch; ANY failure (a broken or incompatible
            PSScriptAnalyzer install, an unexpected internal exception, etc.) is swallowed and an
            empty array is returned. A broken or absent analyzer can only ever ADD issues when it
            works - it must never throw out of here, and never block or fail validation on its
            own account.
    .PARAMETER Code
        The fully assembled feature file text - the function wrapper plus the
        Register-GenAISlashCommand call, i.e. exactly what New-GenAIFeature would write to disk
        (Test-GenAIFeatureBody's $fullCode). Must be the ASSEMBLED file, not the raw model body:
        the body alone (no function wrapper, no param block) is not a syntactically complete
        script, and analyzing it would misreport or miss rules that depend on the real shape (for
        example, an automatic-variable assignment needs to be inside a function body to match how
        it will actually run).
    .OUTPUTS
        [string[]] Zero or more actionable issue strings, one per distinct Error-severity finding,
        in the same voice as Test-GenAIFeatureBody's other issues (a model reading this text back
        as a retry instruction should be able to act on it directly).
    .EXAMPLE
        $issues += @(Get-GenAIScriptAnalyzerIssues -Code $fullCode)
    .NOTES
        PowerShell 7.6+. Private (not exported). No disk I/O: uses -ScriptDefinition (an in-memory
        string), never -Path, so nothing is written to disk that could survive the call or touch a
        real user profile.
    #>
    [CmdletBinding()]
    param(
        [Parameter(Mandatory = $true)][string]$Code
    )

    if (-not (Test-GenAIScriptAnalyzerAvailable)) { return @() }

    $issues = @()
    try {
        $results = @(Invoke-ScriptAnalyzer -ScriptDefinition $Code -ErrorAction Stop)
        foreach ($r in $results) {
            if ([string]$r.Severity -ne 'Error') { continue }
            $issues += ("PSScriptAnalyzer error ({0}): {1}" -f $r.RuleName, $r.Message)
        }
    } catch {
        return @()
    }

    return @($issues)
}
