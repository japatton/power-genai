#requires -Version 7.0
Import-Module (Join-Path $PSScriptRoot '_helpers\TestHelpers.psm1') -Force
Import-PowerGenAIForTest

Describe '/gauntlet — gate 3 and the run lifecycle' {

    BeforeEach {
        $script:saved = @{}
        foreach ($n in 'POWERGENAI_ENABLE_GAUNTLET','POWERGENAI_GAUNTLET_BACKEND','POWERGENAI_GAUNTLET_DEV_UNSANDBOXED') {
            $script:saved[$n] = [Environment]::GetEnvironmentVariable($n)
            [Environment]::SetEnvironmentVariable($n, $null)
        }
        $script:root = Join-Path $TestDrive ([guid]::NewGuid().ToString('N').Substring(0, 8))
        New-Item -ItemType Directory -Path $script:root -Force | Out-Null
    }
    AfterEach {
        foreach ($n in $script:saved.Keys) { [Environment]::SetEnvironmentVariable($n, $script:saved[$n]) }
    }

    It 'registers itself as a slash command' {
        InModuleScope PowerGenAI {
            $script:GenAISlashCommands.ContainsKey('gauntlet') | Should -BeTrue
            $script:GenAISlashCommands['gauntlet'].Type | Should -Be 'Action'
        }
    }

    It 'run refuses when the gates are unset, and NEVER reaches the sandbox' {
        InModuleScope PowerGenAI -Parameters @{ R = $script:root } {
            param($R)
            Mock Invoke-GenAIGauntletSandbox { throw 'the sandbox must not be reached' }
            Mock Invoke-GenAIBuildCall      { throw 'no model call should happen either' }
            Mock Read-GenAIPrompt           { throw 'gate 3 must not be reached before gates 1 and 2 pass' }
            Mock Write-GenAIOutput          { }
            Set-GenAIGauntlet -CommandInput 'run' -Root $R
            Should -Invoke Invoke-GenAIGauntletSandbox -Times 0 -Exactly
            Should -Invoke Invoke-GenAIBuildCall       -Times 0 -Exactly
            Should -Invoke Read-GenAIPrompt            -Times 0 -Exactly
        }
    }

    It 'gate 3: a declined confirmation runs nothing' {
        $env:POWERGENAI_ENABLE_GAUNTLET = '1'
        InModuleScope PowerGenAI -Parameters @{ R = $script:root } {
            param($R)
            Mock Test-GenAIGauntletBackend { [pscustomobject]@{ Qualified = $true; Backend = 'dev-unsandboxed'; Kind = 'dev-unsandboxed'; AccountName = ''; Credential = $null; Reason = '' } }
            Mock Read-GenAIPrompt { 'y' }   # 'y' must NOT be accepted; the gate demands the word
            Mock Invoke-GenAIGauntletSandbox { throw 'must not run' }
            Mock Invoke-GenAIBuildCall { throw 'must not generate' }
            Mock Write-GenAIOutput { }
            Set-GenAIGauntlet -CommandInput 'run --samples 1' -Root $R
            Should -Invoke Invoke-GenAIBuildCall -Times 0 -Exactly
            Should -Invoke Invoke-GenAIGauntletSandbox -Times 0 -Exactly
        }
    }

    It 'gate 3 accepts the typed word and then generates' {
        $env:POWERGENAI_ENABLE_GAUNTLET = '1'
        InModuleScope PowerGenAI -Parameters @{ R = $script:root } {
            param($R)
            Mock Test-GenAIGauntletBackend { [pscustomobject]@{ Qualified = $true; Backend = 'dev-unsandboxed'; Kind = 'dev-unsandboxed'; AccountName = ''; Credential = $null; Reason = '' } }
            Mock Read-GenAIPrompt { 'gauntlet' }
            Mock Invoke-GenAIBuildCall { "here you go`n``````powershell`nexit 0`n``````" }
            Mock Invoke-GenAIGauntletSandbox {
                [pscustomobject]@{ Ran = $true; Refused = ''; Detail = ''; ExitCode = 0; Stdout = ''; Stderr = ''; Info = ''; TimedOut = $false }
            }
            Mock Write-GenAIOutput { }
            Set-GenAIGauntlet -CommandInput 'run --samples 1 --only 01-csvmerge --name t1' -Root $R
            Should -Invoke Invoke-GenAIBuildCall -Times 1 -Exactly
            Test-Path -LiteralPath (Join-Path $R 'Gauntlet\runs\t1\manifest.json') | Should -BeTrue
        }
    }

    It 'list reports the backend as unavailable without pulling a credential' {
        InModuleScope PowerGenAI -Parameters @{ R = $script:root } {
            param($R)
            Mock Get-GenAIGauntletCredential { throw 'no secret should be fetched to answer "list"' }
            $out = @()
            Mock Write-GenAIOutput { $out += $Message } -ParameterFilter { $true }
            { Set-GenAIGauntlet -CommandInput 'list' -Root $R } | Should -Not -Throw
            Should -Invoke Get-GenAIGauntletCredential -Times 0 -Exactly
        }
    }

    It 'defaults to three samples, not one' {
        $env:POWERGENAI_ENABLE_GAUNTLET = '1'
        InModuleScope PowerGenAI -Parameters @{ R = $script:root } {
            param($R)
            Mock Test-GenAIGauntletBackend { [pscustomobject]@{ Qualified = $true; Backend = 'dev-unsandboxed'; Kind = 'dev-unsandboxed'; AccountName = ''; Credential = $null; Reason = '' } }
            Mock Read-GenAIPrompt { 'gauntlet' }
            Mock Invoke-GenAIBuildCall { "``````powershell`nexit 0`n``````" }
            Mock Invoke-GenAIGauntletSandbox {
                [pscustomobject]@{ Ran = $true; Refused = ''; Detail = ''; ExitCode = 0; Stdout = ''; Stderr = ''; Info = ''; TimedOut = $false }
            }
            Mock Write-GenAIOutput { }
            Set-GenAIGauntlet -CommandInput 'run --only 01-csvmerge --name t3' -Root $R
            # 1 spec x 3 samples = 3 generations, because sampling is the default and not opt-in.
            Should -Invoke Invoke-GenAIBuildCall -Times 3 -Exactly
        }
    }
}

Describe 'Compare-GenAIGauntletRun — refuses verdicts the sample size cannot support' {

    It 'calls a one-sample difference indistinguishable' {
        InModuleScope PowerGenAI {
            $l = @{ Name = 'a'; Samples = 3; Specs = @{ s1 = 3 } }
            $r = @{ Name = 'b'; Samples = 3; Specs = @{ s1 = 2 } }
            $c = Compare-GenAIGauntletRun -Left $l -Right $r
            $c.Rows[0].Verdict | Should -Match 'indistinguishable at n=3'
        }
    }

    It 'calls a clear difference' {
        InModuleScope PowerGenAI {
            $l = @{ Name = 'a'; Samples = 5; Specs = @{ s1 = 0 } }
            $r = @{ Name = 'b'; Samples = 5; Specs = @{ s1 = 5 } }
            $c = Compare-GenAIGauntletRun -Left $l -Right $r
            $c.Rows[0].Verdict | Should -Match 'b better by 5'
        }
    }

    It 'reproduces the measured 10-vs-9 case as indistinguishable' {
        InModuleScope PowerGenAI {
            # The real numbers from the dev exercise: two prompt versions six rules apart, three
            # samples over five specs. Reporting a winner here was the mistake this guard prevents.
            $l = @{ Name = 'v17'; Samples = 3; Specs = @{ a = 2; b = 3; c = 3; d = 2; e = 0 } }
            $r = @{ Name = 'v21'; Samples = 3; Specs = @{ a = 3; b = 2; c = 3; d = 1; e = 0 } }
            $c = Compare-GenAIGauntletRun -Left $l -Right $r
            $c.LeftTotal  | Should -Be 10
            $c.RightTotal | Should -Be 9
            $c.Overall | Should -Match 'indistinguishable'
        }
    }
}

Describe 'Format-GenAIGauntletReport' {

    It 'warns loudly when a run used a single sample' {
        InModuleScope PowerGenAI {
            $m = [pscustomobject]@{
                name = 'x'; model = 'm'; prompt = 'skill:s'; promptSha = 'abc'; samples = 1
                specs = @([pscustomobject]@{ id = 's1'; passed = 1; attempts = 1; findings = @() })
            }
            $text = Format-GenAIGauntletReport -Manifest $m
            $text | Should -Match 'anecdote, not a rate'
        }
    }

    It 'puts findings before totals' {
        InModuleScope PowerGenAI {
            $m = [pscustomobject]@{
                name = 'x'; model = 'm'; prompt = 'skill:s'; promptSha = 'abc'; samples = 3
                specs = @([pscustomobject]@{ id = 's1'; passed = 1; attempts = 3; findings = @('s2 [case] exit code 1, expected 0') })
            }
            $text = Format-GenAIGauntletReport -Manifest $m
            $text | Should -Match 'exit code 1, expected 0'
            $text.IndexOf('exit code 1') | Should -BeLessThan $text.IndexOf('across 3 sample')
        }
    }
}

Describe 'Add-GenAIGauntletAuditRecord' {

    It 'appends a line and never throws, even when the path is unwritable' {
        InModuleScope PowerGenAI {
            $r = Join-Path $TestDrive 'auditroot'
            Add-GenAIGauntletAuditRecord -Root $r -Record @{ event = 'test' }
            $log = Join-Path $r 'Logs\gauntlet-audit.jsonl'
            Test-Path -LiteralPath $log | Should -BeTrue
            (Get-Content -LiteralPath $log -Raw) | Should -Match '"event":"test"'

            Mock Add-Content { throw 'disk full' }
            { Add-GenAIGauntletAuditRecord -Root $r -Record @{ event = 'boom' } } | Should -Not -Throw
        }
    }
}
