BeforeAll {
    Import-Module (Join-Path $PSScriptRoot '_helpers\TestHelpers.psm1') -Force -Global
    Import-PowerGenAIForTest
    $script:repoRoot = Split-Path $PSScriptRoot -Parent
}
Describe 'the suite never writes to the real per-user app-data root' {
    # Drift guard, same family as Docs.ReadmeCoverage / Docs.HelpCoverage.
    #
    # Start-GenAIChat's -PersistHistory defaults to $true, and when it is on, startup calls
    # Save-GenAIInputHistory against Get-GenAIHistoryPath - i.e. the DEVELOPER's real history.txt
    # under the app-data root. Two tests invoked it bare and silently rewrote that file on every
    # CI run. Nothing was lost (it is a 500-line input ring), but a test suite must not touch the
    # user's own data, and the trap is invisible at the call site because the offending parameter
    # is the one you did NOT type.
    #
    # Matched via the AST, not a regex: 'Start-GenAIChat' also appears in Describe/It names and in
    # Should -Contain assertions, and a text scan cannot tell those from a real invocation.
    It 'invokes Start-GenAIChat only with -PersistHistory:$false' {
        $offenders = [System.Collections.Generic.List[string]]::new()
        foreach ($f in (Get-ChildItem $PSScriptRoot -Filter '*.Tests.ps1' -Recurse)) {
            $ast = [System.Management.Automation.Language.Parser]::ParseFile($f.FullName, [ref]$null, [ref]$null)
            $calls = @($ast.FindAll({
                param($n)
                $n -is [System.Management.Automation.Language.CommandAst] -and
                $n.GetCommandName() -eq 'Start-GenAIChat'
            }, $true))
            foreach ($c in $calls) {
                $optedOut = @($c.CommandElements | Where-Object {
                    $_ -is [System.Management.Automation.Language.CommandParameterAst] -and
                    $_.ParameterName -eq 'PersistHistory' -and
                    $_.Argument -and $_.Argument.Extent.Text -eq '$false'
                }).Count -gt 0
                if (-not $optedOut) { $offenders.Add("$($f.Name):$($c.Extent.StartLineNumber)") }
            }
        }
        $offenders | Should -BeNullOrEmpty -Because "these invoke Start-GenAIChat with -PersistHistory defaulting to `$true, which rewrites the developer's real history.txt: $($offenders -join ', ')"
    }
}
