BeforeAll {
    Import-Module (Join-Path $PSScriptRoot '_helpers\TestHelpers.psm1') -Force -Global
    Import-PowerGenAIForTest
}

Describe 'Test-GenAIFeatureBody' {
    It 'accepts a clean body with no issues' {
        InModuleScope PowerGenAI {
            $f = [string]([char]96) * 3
            $ai = "COMMAND: greet`nDESCRIPTION: greet someone`n`n${f}powershell`nWrite-Host `"hi `$CommandInput`"`n${f}"
            $r = Test-GenAIFeatureBody -AiText $ai -FeatureName 'Invoke-Greet' -Description 'greet someone'
            $r.Issues.Count | Should -Be 0
            $r.Command | Should -Be 'greet'
        }
    }

    It 'rejects a body that declares a function' {
        InModuleScope PowerGenAI {
            $f = [string]([char]96) * 3
            $ai = "COMMAND: greet`nDESCRIPTION: d`n`n${f}powershell`nfunction Foo { 'x' }`n${f}"
            $r = Test-GenAIFeatureBody -AiText $ai -FeatureName 'Invoke-Greet' -Description 'd'
            ($r.Issues -join ' ') | Should -Match 'Do not declare a function'
        }
    }

    It 'rejects an external API URL' {
        InModuleScope PowerGenAI {
            $f = [string]([char]96) * 3
            $ai = "COMMAND: greet`nDESCRIPTION: d`n`n${f}powershell`n`$u = 'https://api.openai.com/v1/x'`n${f}"
            $r = Test-GenAIFeatureBody -AiText $ai -FeatureName 'Invoke-Greet' -Description 'd'
            ($r.Issues -join ' ') | Should -Match 'external APIs'
        }
    }

    It 'rejects an invalid Invoke-GenAIRestCall parameter' {
        InModuleScope PowerGenAI {
            $f = [string]([char]96) * 3
            $ai = "COMMAND: greet`nDESCRIPTION: d`n`n${f}powershell`nInvoke-GenAIRestCall -Endpoint 'x' -Bogus 1`n${f}"
            $r = Test-GenAIFeatureBody -AiText $ai -FeatureName 'Invoke-Greet' -Description 'd'
            ($r.Issues -join ' ') | Should -Match 'no -Bogus parameter'
        }
    }

    It 'rejects @args splatting' {
        InModuleScope PowerGenAI {
            $f = [string]([char]96) * 3
            $ai = "COMMAND: greet`nDESCRIPTION: d`n`n${f}powershell`nWrite-Host @args`n${f}"
            $r = Test-GenAIFeatureBody -AiText $ai -FeatureName 'Invoke-Greet' -Description 'd'
            ($r.Issues -join ' ') | Should -Match '@args'
        }
    }

    It 'warns (not errors) on a hardcoded model' {
        InModuleScope PowerGenAI {
            $f = [string]([char]96) * 3
            $ai = "COMMAND: greet`nDESCRIPTION: d`n`n${f}powershell`n`$b = @{ model = 'gemini-x'; messages = @() }`n${f}"
            $r = Test-GenAIFeatureBody -AiText $ai -FeatureName 'Invoke-Greet' -Description 'd'
            $r.Issues.Count | Should -Be 0
            ($r.Warnings -join ' ') | Should -Match 'Hardcodes a model'
        }
    }

    It 'derives the command from the function name when COMMAND is missing' {
        InModuleScope PowerGenAI {
            $f = [string]([char]96) * 3
            $ai = "DESCRIPTION: d`n`n${f}powershell`nWrite-Host 'x'`n${f}"
            $r = Test-GenAIFeatureBody -AiText $ai -FeatureName 'Invoke-Weather' -Description 'd'
            $r.Command | Should -Be 'weather'
        }
    }

    It 'suffixes a reserved command name' {
        InModuleScope PowerGenAI {
            $f = [string]([char]96) * 3
            $ai = "COMMAND: clear`nDESCRIPTION: d`n`n${f}powershell`nWrite-Host 'x'`n${f}"
            $r = Test-GenAIFeatureBody -AiText $ai -FeatureName 'Invoke-Clear' -Description 'd'
            $r.Command | Should -Be 'clearcmd'
        }
    }

    It 'flags WillOverwrite when the command already exists' {
        InModuleScope PowerGenAI {
            $f = [string]([char]96) * 3
            $ai = "COMMAND: greet`nDESCRIPTION: d`n`n${f}powershell`nWrite-Host 'x'`n${f}"
            $r = Test-GenAIFeatureBody -AiText $ai -FeatureName 'Invoke-Greet' -Description 'd' -ExistingCommands @('greet', 'models')
            $r.WillOverwrite | Should -BeTrue
        }
    }

    It 'selects the longest fenced block when several are present' {
        InModuleScope PowerGenAI {
            $f = [string]([char]96) * 3
            $ai = "COMMAND: greet`nDESCRIPTION: d`n`n${f}text`nshort`n${f}`n`n${f}powershell`nWrite-Host 'the much longer real body here'`n${f}"
            $r = Test-GenAIFeatureBody -AiText $ai -FeatureName 'Invoke-Greet' -Description 'd'
            $r.FullCode | Should -Match 'the much longer real body here'
        }
    }
}
