BeforeAll {
    Import-Module (Join-Path $PSScriptRoot '_helpers\TestHelpers.psm1') -Force -Global
    Import-PowerGenAIForTest
}

Describe '/init scaffolds POWERGENAI.md' {
    BeforeEach {
        Push-Location $TestDrive
    }
    AfterEach {
        Pop-Location
    }

    It 'registers the init slash command' {
        InModuleScope PowerGenAI {
            $script:GenAISlashCommands.ContainsKey('init') | Should -BeTrue
            $script:GenAISlashCommands['init'].Type | Should -Be 'Action'
        }
    }

    It 'Get-GenAIInitTemplate returns a non-empty string containing POWERGENAI' {
        InModuleScope PowerGenAI {
            $text = Get-GenAIInitTemplate
            $text | Should -BeOfType [string]
            [string]::IsNullOrWhiteSpace($text) | Should -BeFalse
            $text | Should -Match 'POWERGENAI'
        }
    }

    It 'creates POWERGENAI.md in the current directory' {
        InModuleScope PowerGenAI {
            $target = Join-Path (Get-Location) 'POWERGENAI.md'
            Test-Path -LiteralPath $target | Should -BeFalse

            New-GenAIProjectContext -CommandInput ''

            Test-Path -LiteralPath $target | Should -BeTrue
            (Get-Content -LiteralPath $target -Raw) | Should -Match 'POWERGENAI'
        }
    }

    It 'does not overwrite an existing POWERGENAI.md and warns' {
        InModuleScope PowerGenAI {
            $target = Join-Path (Get-Location) 'POWERGENAI.md'

            # Seed an existing file with sentinel content.
            Set-Content -LiteralPath $target -Value 'SENTINEL — do not clobber' -Encoding UTF8
            $before = Get-Content -LiteralPath $target -Raw

            Mock Write-Host { }

            New-GenAIProjectContext -CommandInput ''

            # Content must be unchanged.
            (Get-Content -LiteralPath $target -Raw) | Should -Be $before

            # A Yellow "already exists" warning must have been printed.
            Should -Invoke Write-Host -ParameterFilter {
                $Object -match 'already exists' -and $ForegroundColor -eq 'Yellow'
            }
        }
    }
}
