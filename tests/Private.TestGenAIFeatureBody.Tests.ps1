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

    It 'parses a bare JSON envelope (command, description, commandType, body, testHint)' {
        InModuleScope PowerGenAI {
            $env = '{"command":"weather","description":"Show weather","commandType":"Action","body":"Write-Host $CommandInput","testHint":"/weather Tokyo"}'
            $v = Test-GenAIFeatureBody -AiText $env -FeatureName 'Invoke-Weather' -Description 'weather'
            $v.Issues.Count | Should -Be 0
            $v.Command | Should -Be 'weather'
            $v.Description | Should -Be 'Show weather'
            $v.CommandType | Should -Be 'Action'
            $v.TestHint | Should -Be '/weather Tokyo'
            $v.FullCode | Should -Match 'Write-Host \$CommandInput'
        }
    }
    It 'parses a JSON envelope wrapped in a code fence' {
        InModuleScope PowerGenAI {
            $f = [string]([char]96) * 3
            $env = "${f}json`n{`"command`":`"ping`",`"description`":`"d`",`"commandType`":`"Action`",`"body`":`"Write-Host 'pong'`"}`n${f}"
            $v = Test-GenAIFeatureBody -AiText $env -FeatureName 'Invoke-Ping' -Description 'ping'
            $v.Issues.Count | Should -Be 0
            $v.Command | Should -Be 'ping'
            $v.FullCode | Should -Match "Write-Host 'pong'"
        }
    }
    It 'emits a Prompt-type registration for commandType Prompt' {
        InModuleScope PowerGenAI {
            $env = '{"command":"summary","description":"d","commandType":"Prompt","body":"return (\"Summarize: \" + $CommandInput)"}'
            $v = Test-GenAIFeatureBody -AiText $env -FeatureName 'Get-Summary' -Description 'd'
            $v.CommandType | Should -Be 'Prompt'
            $v.FullCode | Should -Match "-Type 'Prompt'"
        }
    }
    It 'defaults an invalid commandType to Action' {
        InModuleScope PowerGenAI {
            $env = '{"command":"x","description":"d","commandType":"Bogus","body":"Write-Host 1"}'
            (Test-GenAIFeatureBody -AiText $env -FeatureName 'Invoke-X' -Description 'd').CommandType | Should -Be 'Action'
        }
    }
    It 'reports the no-body issue for an envelope whose body is empty' {
        InModuleScope PowerGenAI {
            $env = '{"command":"x","description":"d","commandType":"Action","body":""}'
            $v = Test-GenAIFeatureBody -AiText $env -FeatureName 'Invoke-X' -Description 'd'
            @($v.Issues | Where-Object { $_ -match 'No code body found' }).Count | Should -BeGreaterThan 0
        }
    }
    It 'parses COMMANDTYPE and TESTHINT lines in fence mode' {
        InModuleScope PowerGenAI {
            $f = [string]([char]96) * 3
            $t = "COMMAND: brief`nDESCRIPTION: d`nCOMMANDTYPE: Prompt`nTESTHINT: /brief hello`n`n${f}powershell`nreturn ('Brief: ' + `$CommandInput)`n${f}"
            $v = Test-GenAIFeatureBody -AiText $t -FeatureName 'Get-Brief' -Description 'd'
            $v.CommandType | Should -Be 'Prompt'
            $v.TestHint | Should -Be '/brief hello'
            $v.FullCode | Should -Match "-Type 'Prompt'"
        }
    }
    It 'hard-fails a body that calls a nonexistent command' {
        InModuleScope PowerGenAI {
            $f = [string]([char]96) * 3
            $t = "COMMAND: x`nDESCRIPTION: d`n`n${f}powershell`nGet-FlorpData -Path 'c:\'`n${f}"
            $v = Test-GenAIFeatureBody -AiText $t -FeatureName 'Invoke-X' -Description 'd'
            @($v.Issues | Where-Object { $_ -match "Get-FlorpData" }).Count | Should -BeGreaterThan 0
        }
    }
    It 'reports a repeated unknown command only once' {
        InModuleScope PowerGenAI {
            $f = [string]([char]96) * 3
            $t = "COMMAND: x`nDESCRIPTION: d`n`n${f}powershell`nGet-FlorpData`nGet-FlorpData`nGet-FlorpData`n${f}"
            $v = Test-GenAIFeatureBody -AiText $t -FeatureName 'Invoke-X' -Description 'd'
            @($v.Issues | Where-Object { $_ -match 'Get-FlorpData' }).Count | Should -Be 1
        }
    }
    It 'hard-fails a known command called with a nonexistent parameter' {
        InModuleScope PowerGenAI {
            $f = [string]([char]96) * 3
            $t = "COMMAND: x`nDESCRIPTION: d`n`n${f}powershell`nGet-ChildItem -Florp 5`n${f}"
            $v = Test-GenAIFeatureBody -AiText $t -FeatureName 'Invoke-X' -Description 'd'
            @($v.Issues | Where-Object { $_ -match 'Florp' }).Count | Should -BeGreaterThan 0
        }
    }
    It 'accepts exact, alias, and unambiguous-prefix parameters' {
        InModuleScope PowerGenAI {
            $f = [string]([char]96) * 3
            $t = "COMMAND: x`nDESCRIPTION: d`n`n${f}powershell`nWrite-Host 'hi' -Fore Yellow`nGet-ChildItem -LiteralPath `$env:TEMP | Out-Null`n${f}"
            $v = Test-GenAIFeatureBody -AiText $t -FeatureName 'Invoke-X' -Description 'd'
            $v.Issues.Count | Should -Be 0
        }
    }
    It 'skips dynamic invocations and module-private helpers resolve' {
        InModuleScope PowerGenAI {
            $f = [string]([char]96) * 3
            $t = "COMMAND: x`nDESCRIPTION: d`n`n${f}powershell`n`$c = 'Get-Date'`n& `$c | Out-Null`n`$p = ConvertTo-GenAITextPrompt -Instruction 'go' -Body 'b'`nWrite-Host `$p`n${f}"
            $v = Test-GenAIFeatureBody -AiText $t -FeatureName 'Invoke-X' -Description 'd'
            $v.Issues.Count | Should -Be 0
        }
    }

    It 'warns when a gateway body uses a key the STARK spec does not document' {
        InModuleScope PowerGenAI {
            $f = [string]([char]96) * 3
            $t = "COMMAND: x`nDESCRIPTION: d`n`n${f}powershell`n`$body = @{ model = (Get-GenAIDefaultModel); messages = @(); response_format = @{ type = 'json_object' } }`n`$r = Invoke-GenAIRestCall -Endpoint 'chat/completions' -Body `$body`nWrite-Host `$r`n${f}"
            $v = Test-GenAIFeatureBody -AiText $t -FeatureName 'Invoke-X' -Description 'd'
            @($v.Warnings | Where-Object { $_ -match 'STARK' -and $_ -match 'response_format' }).Count | Should -BeGreaterThan 0
        }
    }
    It 'does not warn for documented gateway body keys' {
        InModuleScope PowerGenAI {
            $f = [string]([char]96) * 3
            $t = "COMMAND: x`nDESCRIPTION: d`n`n${f}powershell`n`$body = @{ model = (Get-GenAIDefaultModel); messages = @(); temperature = 0.2; max_tokens = 100 }`n`$r = Invoke-GenAIRestCall -Endpoint 'chat/completions' -Body `$body`nWrite-Host `$r`n${f}"
            $v = Test-GenAIFeatureBody -AiText $t -FeatureName 'Invoke-X' -Description 'd'
            @($v.Warnings | Where-Object { $_ -match 'STARK' }).Count | Should -Be 0
        }
    }
    It 'warns on PS7-only operators in the body' {
        InModuleScope PowerGenAI {
            $f = [string]([char]96) * 3
            $t = "COMMAND: x`nDESCRIPTION: d`n`n${f}powershell`n`$v = `$a ?? 'fallback'`n${f}"
            $v = Test-GenAIFeatureBody -AiText $t -FeatureName 'Invoke-X' -Description 'd'
            @($v.Warnings + $v.Issues | Where-Object { $_ -match '5\.1|PowerShell 7' }).Count | Should -BeGreaterThan 0
        }
    }
    It 'does not fire the PS7 warning for ?? inside a string' {
        InModuleScope PowerGenAI {
            $f = [string]([char]96) * 3
            $t = "COMMAND: x`nDESCRIPTION: d`n`n${f}powershell`nWrite-Host 'what?? really??'`n${f}"
            $v = Test-GenAIFeatureBody -AiText $t -FeatureName 'Invoke-X' -Description 'd'
            @($v.Warnings | Where-Object { $_ -match 'PowerShell 7' }).Count | Should -Be 0
        }
    }
    It 'does not fire the PS7 warning for ?? inside a here-string' {
        InModuleScope PowerGenAI {
            $f = [string]([char]96) * 3
            $hsOpen = "@'"
            $hsClose = "'@"
            $t = "COMMAND: x`nDESCRIPTION: d`n`n${f}powershell`n`$x = $hsOpen`nwhat?? really??`n$hsClose`nWrite-Host `$x`n${f}"
            $v = Test-GenAIFeatureBody -AiText $t -FeatureName 'Invoke-X' -Description 'd'
            @($v.Warnings | Where-Object { $_ -match 'PowerShell 7' }).Count | Should -Be 0
        }
    }
    It 'warns on non-ASCII characters in the body' {
        InModuleScope PowerGenAI {
            $f = [string]([char]96) * 3
            $em = [string][char]0x2014
            $t = "COMMAND: x`nDESCRIPTION: d`n`n${f}powershell`nWrite-Host 'a${em}b'`n${f}"
            $v = Test-GenAIFeatureBody -AiText $t -FeatureName 'Invoke-X' -Description 'd'
            @($v.Warnings | Where-Object { $_ -match 'ASCII' }).Count | Should -BeGreaterThan 0
        }
    }
    It 'warns when a Prompt-type body also calls the gateway itself' {
        InModuleScope PowerGenAI {
            $env = '{"command":"s","description":"d","commandType":"Prompt","body":"$r = Invoke-GenAIRestCall -Endpoint \"chat/completions\" -Body @{model=(Get-GenAIDefaultModel);messages=@()}\nreturn $r"}'
            $v = Test-GenAIFeatureBody -AiText $env -FeatureName 'Get-S' -Description 'd'
            @($v.Warnings | Where-Object { $_ -match 'Prompt' -and $_ -match 'gateway' }).Count | Should -BeGreaterThan 0
        }
    }
}
