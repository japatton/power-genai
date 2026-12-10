function Get-GenAIDeployBoundary {
    <#
    .SYNOPSIS
        The IL5 deploy boundary as data: what ships, and what must never be copied to the target.
    .DESCRIPTION
        The single definition of the boundary. Three things read it, so they cannot drift apart:
        `build.ps1 -Task Package` builds the deployable from `Ship`; `/doctor` warns when anything in
        `DevOnly` is sitting next to the module; and tests/Build.Package.Tests.ps1 fails when a new
        top-level item is added to the repository without being put in one list or the other.

        Before this existed the boundary was a paragraph in CLAUDE.md and a deploy was a hand copy.

        Names are top-level entries relative to the module root. Pure; reads nothing.
    .EXAMPLE
        (Get-GenAIDeployBoundary).Ship
    .NOTES
        PowerShell 7.6+. `Logs` is neither: it is created at run time beside the module (the
        /buildfeature and /apply audit logs), so it is legitimate on a deployed box and is never
        packaged.
    #>
    [CmdletBinding()]
    param()

    @{
        Ship    = @('PowerGenAI.psd1', 'PowerGenAI.psm1', 'Public', 'Private', 'Skills', 'Gauntlet', 'Roles')
        DevOnly = @('build.ps1', 'tests', 'docs', '.forgejo', '.git', '.gitignore', '.claude', 'CLAUDE.md',
                    'README.md', 'PSScriptAnalyzerSettings.psd1', 'dist', 'testResults.xml', 'coverage.xml')
        Runtime = @('Logs')
    }
}

function Test-GenAIDeployBoundary {
    <#
    .SYNOPSIS
        Lists the dev-only items present beside the module. Empty means the boundary holds.
    .DESCRIPTION
        Checks only for KNOWN dev-only names, so an operator's own file next to the module is never
        reported as a violation. Read-only: it lists one directory and changes nothing.
    .PARAMETER Root
        The module root to inspect. Defaults to the directory this module was loaded from.
    .EXAMPLE
        Test-GenAIDeployBoundary -Root C:\Deploy\PowerGenAI
    .NOTES
        PowerShell 7.6+. Never throws: an unreadable root reports nothing rather than failing
        /doctor.
    #>
    [CmdletBinding()]
    param([string]$Root)

    if ([string]::IsNullOrWhiteSpace($Root)) { $Root = Split-Path -Path $PSScriptRoot -Parent }
    $found = [System.Collections.Generic.List[string]]::new()
    try {
        $devOnly = @((Get-GenAIDeployBoundary).DevOnly)
        foreach ($item in @(Get-ChildItem -LiteralPath $Root -Force -ErrorAction Stop)) {
            if ($devOnly -contains $item.Name) { $found.Add($item.Name) }
        }
    } catch {
        Write-Verbose ('deploy boundary check could not read ' + $Root + ': ' + $_.Exception.Message)
    }
    return @($found | Sort-Object)
}
