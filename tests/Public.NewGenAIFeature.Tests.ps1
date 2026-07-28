BeforeAll {
    Import-Module (Join-Path $PSScriptRoot '_helpers\TestHelpers.psm1') -Force -Global
    Import-PowerGenAIForTest
}

Describe '/buildfeature end-to-end' {
    BeforeEach {
        $script:tmp = Join-Path ([System.IO.Path]::GetTempPath()) ('pgai_' + [guid]::NewGuid().ToString('N'))
        New-Item -ItemType Directory -Path (Join-Path $script:tmp 'Public') -Force | Out-Null
    }
    AfterEach {
        if ($script:tmp -and (Test-Path $script:tmp)) { Remove-Item $script:tmp -Recurse -Force }
    }

    It 'saves and audits a valid feature when the user confirms (y)' {
        $tmp = $script:tmp
        InModuleScope PowerGenAI -Parameters @{ Tmp = $tmp } {
            param($Tmp)
            $f = [string]([char]96) * 3
            $good = "COMMAND: greet`nDESCRIPTION: greet someone`n`n${f}powershell`nWrite-Host `"hi `$CommandInput`"`n${f}"
            Mock Get-Module { [pscustomobject]@{ ModuleBase = $Tmp } } -ParameterFilter { $Name -eq 'PowerGenAI' }
            Mock Test-GenAIJsonModeSupport { $false }
            Mock Get-GenAIFeatureCritique { @() }
            Mock Invoke-GenAIRestCall { New-GatewayResponse -Content $good }
            Mock Read-GenAIPrompt { if ($Prompt -match 'function name') { 'Invoke-Greet' } else { 'y' } }

            New-GenAIFeature -Description 'greet someone'

            Test-Path (Join-Path $Tmp 'Public\Invoke-Greet.ps1') | Should -BeTrue
            $audit = Join-Path $Tmp 'Logs\buildfeature-audit.jsonl'
            Test-Path $audit | Should -BeTrue
            (Get-Content $audit -Raw | ConvertFrom-Json).decision | Should -Be 'saved'
        }
    }

    It 'writes nothing and audits aborted when the user declines (n)' {
        $tmp = $script:tmp
        InModuleScope PowerGenAI -Parameters @{ Tmp = $tmp } {
            param($Tmp)
            $f = [string]([char]96) * 3
            $good = "COMMAND: greet`nDESCRIPTION: greet`n`n${f}powershell`nWrite-Host 'hi'`n${f}"
            Mock Get-Module { [pscustomobject]@{ ModuleBase = $Tmp } } -ParameterFilter { $Name -eq 'PowerGenAI' }
            Mock Test-GenAIJsonModeSupport { $false }
            Mock Get-GenAIFeatureCritique { @() }
            Mock Invoke-GenAIRestCall { New-GatewayResponse -Content $good }
            Mock Read-GenAIPrompt { if ($Prompt -match 'function name') { 'Invoke-Greet' } else { 'n' } }

            New-GenAIFeature -Description 'greet'

            Test-Path (Join-Path $Tmp 'Public\Invoke-Greet.ps1') | Should -BeFalse
            (Get-Content (Join-Path $Tmp 'Logs\buildfeature-audit.jsonl') -Raw | ConvertFrom-Json).decision | Should -Be 'aborted'
        }
    }

    It 'retries after invalid code, then saves the corrected version' {
        $tmp = $script:tmp
        InModuleScope PowerGenAI -Parameters @{ Tmp = $tmp } {
            param($Tmp)
            $f = [string]([char]96) * 3
            $bad  = "COMMAND: greet`nDESCRIPTION: greet`n`n${f}powershell`nfunction Foo { 'x' }`n${f}"
            $good = "COMMAND: greet`nDESCRIPTION: greet`n`n${f}powershell`nWrite-Host 'hi'`n${f}"
            $script:calls = 0
            Mock Get-Module { [pscustomobject]@{ ModuleBase = $Tmp } } -ParameterFilter { $Name -eq 'PowerGenAI' }
            Mock Test-GenAIJsonModeSupport { $false }
            Mock Get-GenAIFeatureCritique { @() }
            Mock Invoke-GenAIRestCall {
                $script:calls++
                if ($script:calls -eq 1) { New-GatewayResponse -Content $bad } else { New-GatewayResponse -Content $good }
            }
            Mock Read-GenAIPrompt { if ($Prompt -match 'function name') { 'Invoke-Greet' } else { 'y' } }

            New-GenAIFeature -Description 'greet'

            $script:calls | Should -BeGreaterOrEqual 2
            Test-Path (Join-Path $Tmp 'Public\Invoke-Greet.ps1') | Should -BeTrue
            # The second call's message history must include the validation issue text.
            Should -Invoke Invoke-GenAIRestCall -ParameterFilter {
                @($Body.messages | Where-Object { $_.content -match 'Do not declare a function' }).Count -gt 0
            }
        }
    }

    It 'builds from a JSON envelope in JSON mode with the documented knobs set' {
        $tmp = $script:tmp
        InModuleScope PowerGenAI -Parameters @{ Tmp = $tmp } {
            param($Tmp)
            $env = '{"command":"greet","description":"greet someone","commandType":"Action","body":"Write-Host (\"hi \" + $CommandInput)","testHint":"/greet world"}'
            Mock Get-Module { [pscustomobject]@{ ModuleBase = $Tmp } } -ParameterFilter { $Name -eq 'PowerGenAI' }
            Mock Test-GenAIJsonModeSupport { $true }
            Mock Get-GenAIFeatureCritique { @() }
            Mock Invoke-GenAIRestCall { New-GatewayResponse -Content $env }
            Mock Read-GenAIPrompt { if ($Prompt -match 'function name') { 'Invoke-Greet' } else { 'y' } }

            New-GenAIFeature -Description 'greet someone'

            Test-Path (Join-Path $Tmp 'Public\Invoke-Greet.ps1') | Should -BeTrue
            Should -Invoke Invoke-GenAIRestCall -ParameterFilter {
                $Body.temperature -eq 0.2 -and $Body.max_tokens -eq 4000 -and $Body.response_format.type -eq 'json_object'
            }
            $audit = Get-Content (Join-Path $Tmp 'Logs\buildfeature-audit.jsonl') -Raw | ConvertFrom-Json
            $audit.jsonMode | Should -BeTrue
            $audit.testHint | Should -Be '/greet world'
            $audit.commandType | Should -Be 'Action'
            $audit.attempts | Should -Be 1
        }
    }
    It 'builds a Prompt-type feature whose file registers with -Type Prompt' {
        $tmp = $script:tmp
        InModuleScope PowerGenAI -Parameters @{ Tmp = $tmp } {
            param($Tmp)
            $env = '{"command":"brief","description":"summarize input","commandType":"Prompt","body":"return (\"Summarize: \" + $CommandInput)"}'
            Mock Get-Module { [pscustomobject]@{ ModuleBase = $Tmp } } -ParameterFilter { $Name -eq 'PowerGenAI' }
            Mock Test-GenAIJsonModeSupport { $true }
            Mock Get-GenAIFeatureCritique { @() }
            Mock Invoke-GenAIRestCall { New-GatewayResponse -Content $env }
            Mock Read-GenAIPrompt { if ($Prompt -match 'function name') { 'Get-Brief' } else { 'y' } }

            New-GenAIFeature -Description 'summarize input'

            (Get-Content (Join-Path $Tmp 'Public\Get-Brief.ps1') -Raw) | Should -Match "-Type 'Prompt'"
        }
    }
    It 'falls back to fence mode when the probe says no JSON support' {
        $tmp = $script:tmp
        InModuleScope PowerGenAI -Parameters @{ Tmp = $tmp } {
            param($Tmp)
            $f = [string]([char]96) * 3
            $good = "COMMAND: greet`nDESCRIPTION: greet`n`n${f}powershell`nWrite-Host 'hi'`n${f}"
            Mock Get-Module { [pscustomobject]@{ ModuleBase = $Tmp } } -ParameterFilter { $Name -eq 'PowerGenAI' }
            Mock Test-GenAIJsonModeSupport { $false }
            Mock Get-GenAIFeatureCritique { @() }
            Mock Invoke-GenAIRestCall { New-GatewayResponse -Content $good }
            Mock Read-GenAIPrompt { if ($Prompt -match 'function name') { 'Invoke-Greet' } else { 'y' } }

            New-GenAIFeature -Description 'greet'

            Test-Path (Join-Path $Tmp 'Public\Invoke-Greet.ps1') | Should -BeTrue
            Should -Invoke Invoke-GenAIRestCall -ParameterFilter { $null -eq $Body.response_format }
            (Get-Content (Join-Path $Tmp 'Logs\buildfeature-audit.jsonl') -Raw | ConvertFrom-Json).jsonMode | Should -BeFalse
        }
    }
    It 'sends a PowerShell 7 contract with no 5.1 references in the system prompt' {
        $tmp = $script:tmp
        InModuleScope PowerGenAI -Parameters @{ Tmp = $tmp } {
            param($Tmp)
            $f = [string]([char]96) * 3
            $good = "COMMAND: greet`nDESCRIPTION: greet`n`n${f}powershell`nWrite-Host 'hi'`n${f}"
            Mock Get-Module { [pscustomobject]@{ ModuleBase = $Tmp } } -ParameterFilter { $Name -eq 'PowerGenAI' }
            Mock Test-GenAIJsonModeSupport { $false }
            Mock Get-GenAIFeatureCritique { @() }
            Mock Invoke-GenAIRestCall { New-GatewayResponse -Content $good }
            Mock Read-GenAIPrompt { if ($Prompt -match 'function name') { 'Invoke-Greet' } else { 'y' } }

            New-GenAIFeature -Description 'greet'

            Should -Invoke Invoke-GenAIRestCall -ParameterFilter {
                $Body.messages[0].content -match 'PowerShell 7' -and
                $Body.messages[0].content -notmatch 'Windows PowerShell 5\.1'
            }
        }
    }
    It 'runs one critique revision then saves, recording critiqueIssues' {
        $tmp = $script:tmp
        InModuleScope PowerGenAI -Parameters @{ Tmp = $tmp } {
            param($Tmp)
            $f = [string]([char]96) * 3
            $good = "COMMAND: greet`nDESCRIPTION: greet`n`n${f}powershell`nWrite-Host 'hi'`n${f}"
            $script:critCalls = 0
            Mock Get-Module { [pscustomobject]@{ ModuleBase = $Tmp } } -ParameterFilter { $Name -eq 'PowerGenAI' }
            Mock Test-GenAIJsonModeSupport { $false }
            Mock Invoke-GenAIRestCall { New-GatewayResponse -Content $good }
            Mock Get-GenAIFeatureCritique { $script:critCalls++; if ($script:critCalls -eq 1) { @('uses a risky pattern') } else { @() } }
            Mock Read-GenAIPrompt { if ($Prompt -match 'function name') { 'Invoke-Greet' } else { 'y' } }

            New-GenAIFeature -Description 'greet'

            $script:critCalls | Should -Be 2
            Should -Invoke Invoke-GenAIRestCall -Times 2 -Exactly
            Test-Path (Join-Path $Tmp 'Public\Invoke-Greet.ps1') | Should -BeTrue
        }
    }
    It 'persistent critique issues do not block the save and are audited' {
        $tmp = $script:tmp
        InModuleScope PowerGenAI -Parameters @{ Tmp = $tmp } {
            param($Tmp)
            $f = [string]([char]96) * 3
            $good = "COMMAND: greet`nDESCRIPTION: greet`n`n${f}powershell`nWrite-Host 'hi'`n${f}"
            Mock Get-Module { [pscustomobject]@{ ModuleBase = $Tmp } } -ParameterFilter { $Name -eq 'PowerGenAI' }
            Mock Test-GenAIJsonModeSupport { $false }
            Mock Invoke-GenAIRestCall { New-GatewayResponse -Content $good }
            Mock Get-GenAIFeatureCritique { @('still suspicious') }
            Mock Read-GenAIPrompt { if ($Prompt -match 'function name') { 'Invoke-Greet' } else { 'y' } }

            New-GenAIFeature -Description 'greet'

            Test-Path (Join-Path $Tmp 'Public\Invoke-Greet.ps1') | Should -BeTrue
            $audit = Get-Content (Join-Path $Tmp 'Logs\buildfeature-audit.jsonl') -Raw | ConvertFrom-Json
            @($audit.critiqueIssues).Count | Should -Be 1
        }
    }
    It 'shows a one-line notice when the critique could not run, and still saves normally' {
        # Regression test for the ollama case: GENAI_FAST_MODEL unresolved on a non-stark provider
        # made Get-GenAIFeatureCritique's underlying call throw, its catch returned @(), and
        # /buildfeature silently reported "0 concerns" - indistinguishable from a clean pass. The
        # mock below reproduces exactly what the real function does on failure: it sets the
        # $script:genAICritiqueFailed side channel to $true and still returns an empty array, so
        # this test exercises the CALLER's handling of that channel, not the helper itself (the
        # helper's own failure paths are covered in Private.BuildFeatureHelpers.Tests.ps1).
        $tmp = $script:tmp
        InModuleScope PowerGenAI -Parameters @{ Tmp = $tmp } {
            param($Tmp)
            $f = [string]([char]96) * 3
            $good = "COMMAND: greet`nDESCRIPTION: greet`n`n${f}powershell`nWrite-Host 'hi'`n${f}"
            $script:shown = [System.Collections.Generic.List[string]]::new()
            Mock Get-Module { [pscustomobject]@{ ModuleBase = $Tmp } } -ParameterFilter { $Name -eq 'PowerGenAI' }
            Mock Test-GenAIJsonModeSupport { $false }
            Mock Invoke-GenAIRestCall { New-GatewayResponse -Content $good }
            Mock Read-GenAIPrompt { if ($Prompt -match 'function name') { 'Invoke-Greet' } else { 'y' } }
            Mock Get-GenAIFeatureCritique { $script:genAICritiqueFailed = $true; @() }
            Mock Write-GenAIOutput { $script:shown.Add([string]$Text) }

            New-GenAIFeature -Description 'greet'

            ($script:shown -join "`n") | Should -Match 'did not run'
            # Advisory-only: the build must still complete and save despite the failed critique.
            Test-Path (Join-Path $Tmp 'Public\Invoke-Greet.ps1') | Should -BeTrue
            (Get-Content (Join-Path $Tmp 'Logs\buildfeature-audit.jsonl') -Raw | ConvertFrom-Json).decision | Should -Be 'saved'
        }
    }
    It 'shows no critique-unavailable notice when the critique runs clean (no concerns)' {
        # The other half of the same regression test: a genuinely clean review (real call, 0
        # concerns) must NOT show the "did not run" notice - otherwise the two states (clean pass
        # vs. could-not-run) would be indistinguishable again, just with the failure mode flipped.
        $tmp = $script:tmp
        InModuleScope PowerGenAI -Parameters @{ Tmp = $tmp } {
            param($Tmp)
            $f = [string]([char]96) * 3
            $good = "COMMAND: greet`nDESCRIPTION: greet`n`n${f}powershell`nWrite-Host 'hi'`n${f}"
            $script:shown = [System.Collections.Generic.List[string]]::new()
            Mock Get-Module { [pscustomobject]@{ ModuleBase = $Tmp } } -ParameterFilter { $Name -eq 'PowerGenAI' }
            Mock Test-GenAIJsonModeSupport { $false }
            Mock Invoke-GenAIRestCall { New-GatewayResponse -Content $good }
            Mock Read-GenAIPrompt { if ($Prompt -match 'function name') { 'Invoke-Greet' } else { 'y' } }
            Mock Get-GenAIFeatureCritique { $script:genAICritiqueFailed = $false; @() }
            Mock Write-GenAIOutput { $script:shown.Add([string]$Text) }

            New-GenAIFeature -Description 'greet'

            ($script:shown -join "`n") | Should -Not -Match 'did not run'
            Test-Path (Join-Path $Tmp 'Public\Invoke-Greet.ps1') | Should -BeTrue
        }
    }
    It 'injects an --example command source into the system prompt' {
        $tmp = $script:tmp
        InModuleScope PowerGenAI -Parameters @{ Tmp = $tmp } {
            param($Tmp)
            $f = [string]([char]96) * 3
            $good = "COMMAND: greet`nDESCRIPTION: greet`n`n${f}powershell`nWrite-Host 'hi'`n${f}"
            Mock Get-Module { [pscustomobject]@{ ModuleBase = $Tmp } } -ParameterFilter { $Name -eq 'PowerGenAI' }
            Mock Test-GenAIJsonModeSupport { $false }
            Mock Get-GenAIFeatureCritique { @() }
            Mock Invoke-GenAIRestCall { New-GatewayResponse -Content $good }
            Mock Read-GenAIPrompt { if ($Prompt -match 'function name') { 'Invoke-Greet' } else { 'y' } }

            New-GenAIFeature -Description 'greet someone --example vet-command'

            # 'Reference implementation' is only appended when the example source actually resolved,
            # so this single match proves the injection happened.
            Should -Invoke Invoke-GenAIRestCall -ParameterFilter {
                $Body.messages[0].content -match 'Reference implementation'
            }
            $audit = Get-Content (Join-Path $Tmp 'Logs\buildfeature-audit.jsonl') -Raw | ConvertFrom-Json
            $audit.exampleUsed | Should -Be 'vet-command'
        }
    }
    It 'rejects an --example-only request without calling the gateway' {
        $tmp = $script:tmp
        InModuleScope PowerGenAI -Parameters @{ Tmp = $tmp } {
            param($Tmp)
            Mock Get-Module { [pscustomobject]@{ ModuleBase = $Tmp } } -ParameterFilter { $Name -eq 'PowerGenAI' }
            Mock Test-GenAIJsonModeSupport { $false }
            Mock Get-GenAIFeatureCritique { @() }
            Mock Invoke-GenAIRestCall { }
            Mock Read-GenAIPrompt { 'Invoke-Greet' }

            New-GenAIFeature -Description '--example vet-command'

            Should -Invoke Invoke-GenAIRestCall -Times 0 -Exactly
        }
    }
    It 'carries the users original request into the generated help and a non-empty registered description when the model omits its own DESCRIPTION header' {
        # Regression test for a case-insensitive variable collision: New-GenAIFeature used to
        # declare a local $description (any case collides with the -Description PARAMETER in
        # PowerShell), which blanked the user's request before Test-GenAIFeatureBody ever saw
        # it. The model response below deliberately has NO "DESCRIPTION:" header, so the ONLY
        # source of a description is Test-GenAIFeatureBody's fallback to the original request.
        $tmp = $script:tmp
        InModuleScope PowerGenAI -Parameters @{ Tmp = $tmp } {
            param($Tmp)
            $f = [string]([char]96) * 3
            $noHeader = "${f}powershell`nWrite-Host 'hi'`n${f}"
            Mock Get-Module { [pscustomobject]@{ ModuleBase = $Tmp } } -ParameterFilter { $Name -eq 'PowerGenAI' }
            Mock Test-GenAIJsonModeSupport { $false }
            Mock Get-GenAIFeatureCritique { @() }
            Mock Invoke-GenAIRestCall { New-GatewayResponse -Content $noHeader }
            Mock Read-GenAIPrompt { if ($Prompt -match 'function name') { 'Invoke-Greet' } else { 'y' } }

            New-GenAIFeature -Description 'greet a visitor by name over the gateway'

            $content = Get-Content (Join-Path $Tmp 'Public\Invoke-Greet.ps1') -Raw
            $content | Should -Match 'Original request: greet a visitor by name over the gateway'
            $content | Should -Match "-Description 'greet a visitor by name over the gateway'"

            $audit = Get-Content (Join-Path $Tmp 'Logs\buildfeature-audit.jsonl') -Raw | ConvertFrom-Json
            $audit.request | Should -Be 'greet a visitor by name over the gateway'
            $audit.description | Should -Not -BeNullOrEmpty
        }
    }
    It 'keeps the users original request as the original request across a retry (no cross-attempt substitution)' {
        # Regression test for the SECOND consequence of the same collision: on a retry, the
        # loop used to assign the model's extracted description back into the shared
        # $description/$Description slot, so attempt 2's "original request" became attempt 1's
        # model-authored description instead of what the user actually typed. Neither model
        # reply here includes a DESCRIPTION: header, so if the collision were still present the
        # first (invalid, retried) attempt's fallback-to-blank would poison the second attempt.
        $tmp = $script:tmp
        InModuleScope PowerGenAI -Parameters @{ Tmp = $tmp } {
            param($Tmp)
            $f = [string]([char]96) * 3
            $bad  = "${f}powershell`nfunction Foo { 'x' }`n${f}"
            $good = "${f}powershell`nWrite-Host 'hi'`n${f}"
            $script:calls = 0
            Mock Get-Module { [pscustomobject]@{ ModuleBase = $Tmp } } -ParameterFilter { $Name -eq 'PowerGenAI' }
            Mock Test-GenAIJsonModeSupport { $false }
            Mock Get-GenAIFeatureCritique { @() }
            Mock Invoke-GenAIRestCall {
                $script:calls++
                if ($script:calls -eq 1) { New-GatewayResponse -Content $bad } else { New-GatewayResponse -Content $good }
            }
            Mock Read-GenAIPrompt { if ($Prompt -match 'function name') { 'Invoke-Greet' } else { 'y' } }

            New-GenAIFeature -Description 'the users real original request text'

            $script:calls | Should -BeGreaterOrEqual 2
            $content = Get-Content (Join-Path $Tmp 'Public\Invoke-Greet.ps1') -Raw
            $content | Should -Match 'Original request: the users real original request text'

            $audit = Get-Content (Join-Path $Tmp 'Logs\buildfeature-audit.jsonl') -Raw | ConvertFrom-Json
            $audit.request | Should -Be 'the users real original request text'
        }
    }
    It 'shows a diff preview when overwriting an existing feature file' {
        $tmp = $script:tmp
        InModuleScope PowerGenAI -Parameters @{ Tmp = $tmp } {
            param($Tmp)
            Set-Content -Path (Join-Path $Tmp 'Public\Invoke-Greet.ps1') -Value "old content line" -Encoding UTF8
            $f = [string]([char]96) * 3
            $good = "COMMAND: greet`nDESCRIPTION: greet`n`n${f}powershell`nWrite-Host 'hi'`n${f}"
            Mock Get-Module { [pscustomobject]@{ ModuleBase = $Tmp } } -ParameterFilter { $Name -eq 'PowerGenAI' }
            Mock Test-GenAIJsonModeSupport { $false }
            Mock Get-GenAIFeatureCritique { @() }
            Mock Invoke-GenAIRestCall { New-GatewayResponse -Content $good }
            Mock Read-GenAIPrompt { if ($Prompt -match 'function name') { 'Invoke-Greet' } else { 'y' } }
            Mock Get-GenAIDiffPreview { @('- old content line', '+ new line') }

            New-GenAIFeature -Description 'greet'

            Should -Invoke Get-GenAIDiffPreview -Times 1 -Exactly
        }
    }
}
