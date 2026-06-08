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
            Mock Invoke-GenAIRestCall { New-GatewayResponse -Content $good }
            Mock Read-Host { if ($Prompt -match 'function name') { 'Invoke-Greet' } else { 'y' } }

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
            Mock Invoke-GenAIRestCall { New-GatewayResponse -Content $good }
            Mock Read-Host { if ($Prompt -match 'function name') { 'Invoke-Greet' } else { 'n' } }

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
            Mock Invoke-GenAIRestCall {
                $script:calls++
                if ($script:calls -eq 1) { New-GatewayResponse -Content $bad } else { New-GatewayResponse -Content $good }
            }
            Mock Read-Host { if ($Prompt -match 'function name') { 'Invoke-Greet' } else { 'y' } }

            New-GenAIFeature -Description 'greet'

            $script:calls | Should -BeGreaterOrEqual 2
            Test-Path (Join-Path $Tmp 'Public\Invoke-Greet.ps1') | Should -BeTrue
        }
    }
}
