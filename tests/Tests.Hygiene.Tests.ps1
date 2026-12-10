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
Describe 'Import-PowerGenAIForTest redirects the app-data root for the whole test process' {
    # Dynamic counterpart to the AST guard above: proves the harness-level fix, not just one call
    # site. Every store function (Save-GenAIMemory among them) takes an optional -Root so tests can
    # point it at $TestDrive, but nothing enforced it - a forgotten -Root silently fell through to
    # Get-GenAIAppDataRoot and wrote the developer's REAL profile. This happened four times in this
    # project (three review probes, one implementer mutation) before Import-PowerGenAIForTest was
    # extended to redirect $env:APPDATA for the whole process. This test calls Save-GenAIMemory with
    # NO -Root and asserts the write landed under the redirected root and - the meaningful half -
    # that nothing was created at the real, un-redirected path.
    It 'a memory-store call with no -Root lands under the redirected root, not the real profile' {
        # Compute what Get-GenAIAppDataRoot would resolve to WITHOUT the test-harness redirect, by
        # reading it with APPDATA/USERPROFILE cleared - the same fallback chain the function itself
        # uses (APPDATA -> USERPROFILE -> HOME/.config -> temp), so this is the developer's actual
        # real root on whatever platform the suite runs on, not a hardcoded guess.
        $savedAppData = $env:APPDATA
        $savedUserProfile = $env:USERPROFILE
        try {
            Remove-Item Env:\APPDATA -ErrorAction SilentlyContinue
            Remove-Item Env:\USERPROFILE -ErrorAction SilentlyContinue
            $realRoot = InModuleScope PowerGenAI { Get-GenAIAppDataRoot }
        } finally {
            $env:APPDATA = $savedAppData
            if ($null -ne $savedUserProfile) { $env:USERPROFILE = $savedUserProfile }
        }
        $realFactPath = Join-Path $realRoot 'Memory/global' 'zz-appdata-isolation-canary.md'

        $mem = @{
            Name = 'zz-appdata-isolation-canary'; Description = 'canary'; Type = 'user'
            Triggers = @('canary'); Source = 'human'; Created = 'c'; Updated = 'u'
            Body = 'proves a forgotten -Root cannot reach the real profile'
        }
        InModuleScope PowerGenAI -Parameters @{ M = $mem } {
            param($M)
            Save-GenAIMemory -Memory $M -Scope global -NoHistory | Out-Null
        }

        $realFactPath | Should -Not -Exist -Because 'a call with no -Root must never touch the developer real profile'

        $redirectedFactPath = Join-Path $env:APPDATA 'PowerGenAI/Memory/global' 'zz-appdata-isolation-canary.md'
        $redirectedFactPath | Should -Exist -Because 'the un-Rooted call should still land somewhere - the redirected scratch root'
    }
}

Describe 'no string swallows a variable into a trailing question mark' {
    # "Delete checkpoint #$id? (y/N)" does not print the id. '?' is a legal variable-name character
    # in PowerShell 7, so that is a lookup of a variable called 'id?', which does not exist, and the
    # prompt reads "Delete checkpoint # (y/N)". It parses cleanly and no analyzer rule flags it; two
    # confirm prompts shipped that way. Write "${id}?" instead.
    It 'has no variable whose name ends in "?" anywhere in the shipped code' {
        $offenders = [System.Collections.Generic.List[string]]::new()
        $files = @(Get-ChildItem (Join-Path $script:repoRoot 'Public'), (Join-Path $script:repoRoot 'Private') -Filter '*.ps1' -Recurse) +
                 @(Get-Item (Join-Path $script:repoRoot 'PowerGenAI.psm1'))
        foreach ($f in $files) {
            $ast = [System.Management.Automation.Language.Parser]::ParseFile($f.FullName, [ref]$null, [ref]$null)
            $vars = @($ast.FindAll({
                param($n)
                $n -is [System.Management.Automation.Language.VariableExpressionAst] -and
                $n.VariablePath.UserPath -ne '?' -and $n.VariablePath.UserPath.EndsWith('?')
            }, $true))
            foreach ($v in $vars) { $offenders.Add("$($f.Name):$($v.Extent.StartLineNumber) `$$($v.VariablePath.UserPath)") }
        }
        $offenders | Should -BeNullOrEmpty -Because "these read a variable whose name ends in '?', which is almost certainly `"`$name?`" meant as `"`${name}?`": $($offenders -join ', ')"
    }

    It 'the guard itself fires on the pattern it exists to catch' {
        $ast = [System.Management.Automation.Language.Parser]::ParseInput('"Delete #$id? (y/N)"; "ok ${id}? $?"', [ref]$null, [ref]$null)
        $hits = @($ast.FindAll({
            param($n)
            $n -is [System.Management.Automation.Language.VariableExpressionAst] -and
            $n.VariablePath.UserPath -ne '?' -and $n.VariablePath.UserPath.EndsWith('?')
        }, $true))
        $hits.Count | Should -Be 1
        $hits[0].VariablePath.UserPath | Should -Be 'id?'
    }
}
