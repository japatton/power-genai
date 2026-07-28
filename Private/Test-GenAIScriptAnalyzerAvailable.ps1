function Test-GenAIScriptAnalyzerAvailable {
    <#
    .SYNOPSIS
        Reports whether PSScriptAnalyzer is installed and resolvable in this session.
    .DESCRIPTION
        Graceful-degradation seam for the /buildfeature PSScriptAnalyzer gate (see
        Get-GenAIScriptAnalyzerIssues). PSScriptAnalyzer is a dev/CI-only dependency -
        build.ps1's Bootstrap task installs it for "online dev/CI; outside IL5" - and it is NOT
        part of the IL5 deploy subset (only PowerGenAI.psd1/.psm1, Public\, Private\, Skills\,
        Roles\ ship there). An IL5 box may therefore have no PSScriptAnalyzer module at all, so
        this probe MUST stay a simple, side-effect-free existence check: it never imports or
        installs PSScriptAnalyzer, and it never throws.

        Do NOT "simplify" this away (e.g. by assuming Invoke-ScriptAnalyzer always exists) - that
        would turn an optional advisory check into a hard runtime dependency and break
        /buildfeature entirely on a box where PSScriptAnalyzer isn't present.
    .OUTPUTS
        [bool] $true when Invoke-ScriptAnalyzer resolves to a real command in this session,
        $false otherwise - including when the probe itself throws for any reason.
    .EXAMPLE
        if (Test-GenAIScriptAnalyzerAvailable) { $issues = Get-GenAIScriptAnalyzerIssues -Code $fullCode }
    .NOTES
        PowerShell 7.6+. Private (not exported). Pure query: no I/O beyond command discovery.
    #>
    [CmdletBinding()]
    param()

    try {
        return [bool](Get-Command -Name 'Invoke-ScriptAnalyzer' -ErrorAction SilentlyContinue)
    } catch {
        return $false
    }
}
