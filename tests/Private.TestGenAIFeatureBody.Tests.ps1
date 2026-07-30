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
            # An ALLOWLIST, not the function's real signature: -TimeoutSec exists on
            # Invoke-GenAIRestCall but is reserved for the internal distillation path, so the message
            # says "may not be called with" rather than "has no".
            ($r.Issues -join ' ') | Should -Match 'may not be called with -Bogus'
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
    It 'reports a clean issue (not a throw) for a command name containing a wildcard metacharacter' {
        InModuleScope PowerGenAI {
            $f = [string]([char]96) * 3
            # Reproduces a real /buildfeature generation: a model emitted a command-name token
            # containing '[' (e.g. 'foo[bar'). Get-Command -Name 'foo[bar' -ErrorAction
            # SilentlyContinue THROWS a WildcardPatternException (the ErrorAction common parameter
            # does not suppress it - see Test-GenAIFeatureBody.ps1's command-resolution comment).
            # This must surface as the ordinary unknown-command issue, not an unhandled exception.
            $t = "COMMAND: x`nDESCRIPTION: d`n`n${f}powershell`nfoo[bar 1 2`n${f}"
            $v = Test-GenAIFeatureBody -AiText $t -FeatureName 'Invoke-X' -Description 'd'
            @($v.Issues | Where-Object { $_ -match "Unknown command 'foo\[bar'" }).Count | Should -Be 1
        }
    }
    It 'does not let a typo containing ], *, or ? wildcard-match a real cmdlet it is not' {
        InModuleScope PowerGenAI {
            $f = [string]([char]96) * 3
            # Unlike an unbalanced '[', a lone ']', '*', or '?' does not make Get-Command THROW -
            # it makes it do a WILDCARD SEARCH instead of an exact-name lookup. Each of these bogus
            # tokens is a wildcard pattern that happens to match the real 'Get-ChildItem' (a
            # character class, a star, and a single-char wildcard respectively). Without escaping,
            # Get-Command -Name would resolve the typo to Get-ChildItem and NO issue would be
            # reported - silently accepting broken generated code. Each must instead be flagged as
            # its own unknown command.
            foreach ($bogus in @('Get-ChildIt[e]m', 'Get-ChildIt*m', 'Get-Chil?Item')) {
                $t = "COMMAND: x`nDESCRIPTION: d`n`n${f}powershell`n$bogus`n${f}"
                $v = Test-GenAIFeatureBody -AiText $t -FeatureName 'Invoke-X' -Description 'd'
                @($v.Issues | Where-Object { $_ -match [regex]::Escape("Unknown command '$bogus'") }).Count | Should -Be 1
            }
        }
    }
    It 'still resolves an ordinary real cmdlet and still flags a genuinely unknown ordinary name' {
        InModuleScope PowerGenAI {
            $f = [string]([char]96) * 3
            # Guards against the fix over-correcting: escaping (WildcardPattern]::Escape) must be a
            # no-op for names with no metacharacters, so real commands keep resolving and bogus
            # ordinary names keep being flagged exactly as before.
            $t = "COMMAND: x`nDESCRIPTION: d`n`n${f}powershell`nGet-ChildItem -Path `$env:TEMP | Out-Null`nGet-TotallyBogusThing`n${f}"
            $v = Test-GenAIFeatureBody -AiText $t -FeatureName 'Invoke-X' -Description 'd'
            @($v.Issues | Where-Object { $_ -match 'Get-ChildItem' }).Count | Should -Be 0
            @($v.Issues | Where-Object { $_ -match "Unknown command 'Get-TotallyBogusThing'" }).Count | Should -Be 1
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
    It 'warns when a Prompt-type body also calls the gateway itself' {
        InModuleScope PowerGenAI {
            $env = '{"command":"s","description":"d","commandType":"Prompt","body":"$r = Invoke-GenAIRestCall -Endpoint \"chat/completions\" -Body @{model=(Get-GenAIDefaultModel);messages=@()}\nreturn $r"}'
            $v = Test-GenAIFeatureBody -AiText $env -FeatureName 'Get-S' -Description 'd'
            @($v.Warnings | Where-Object { $_ -match 'Prompt' -and $_ -match 'gateway' }).Count | Should -BeGreaterThan 0
        }
    }

    # --- Unassigned-variable gate tests ---

    It 'flags a variable that is read but never assigned' {
        InModuleScope PowerGenAI {
            $f = [string]([char]96) * 3
            $ai = "COMMAND: readfile`nDESCRIPTION: read a file`n`n${f}powershell`n`$content = Get-Content -Path `$FilePath -Raw`nWrite-Host `$content`n${f}"
            $r = Test-GenAIFeatureBody -AiText $ai -FeatureName 'Invoke-ReadFile' -Description 'read a file'
            $combined = $r.Issues -join ' '
            $combined | Should -Match 'FilePath'
            $combined | Should -Match 'never assigned'
            $combined | Should -Match 'CommandInput'
        }
    }

    It 'accepts a variable assigned from CommandInput before use' {
        InModuleScope PowerGenAI {
            $f = [string]([char]96) * 3
            $ai = "COMMAND: readfile`nDESCRIPTION: read a file`n`n${f}powershell`n`$path = `$CommandInput.Trim()`nGet-Content -Path `$path -Raw | Write-Host`n${f}"
            $r = Test-GenAIFeatureBody -AiText $ai -FeatureName 'Invoke-ReadFile' -Description 'read a file'
            ($r.Issues | Where-Object { $_ -match 'never assigned' }).Count | Should -Be 0
        }
    }

    It 'allows automatic, env, script, and pipeline variables' {
        InModuleScope PowerGenAI {
            $f = [string]([char]96) * 3
            $body = @'
@('a','b','c') | ForEach-Object { Write-Host $_ }
$home = $env:USERPROFILE
Write-Host $home
if ($script:genAIChatHistory) { Write-Host 'has history' }
if ($null -eq $CommandInput) { return }
if ($true) { Write-Host 'ok' }
'x' -match 'x' | Out-Null
Write-Host $Matches[0]
Write-Host $LASTEXITCODE
'@
            $ai = "COMMAND: autovars`nDESCRIPTION: d`n`n${f}powershell`n$body`n${f}"
            $r = Test-GenAIFeatureBody -AiText $ai -FeatureName 'Invoke-AutoVars' -Description 'd'
            ($r.Issues | Where-Object { $_ -match 'never assigned' }).Count | Should -Be 0
        }
    }

    It 'flags the exact live failure shape' {
        InModuleScope PowerGenAI {
            $f = [string]([char]96) * 3
            $ai = "COMMAND: readfile`nDESCRIPTION: read a file`n`n${f}powershell`nif ([string]::IsNullOrWhiteSpace(`$CommandInput)) { return }`n`$response = Invoke-GenAIRestCall -Endpoint 'chat/completions' -Body @{ model = (Get-GenAIDefaultModel); messages = @(@{ role = 'user'; content = (Get-Content -Path `$path -Raw) }) }`n${f}"
            $r = Test-GenAIFeatureBody -AiText $ai -FeatureName 'Invoke-ReadFile' -Description 'read a file'
            $combined = $r.Issues -join ' '
            $combined | Should -Match 'path'
            $combined | Should -Match 'never assigned'
        }
    }

    # --- PSScriptAnalyzer gate (fix 1/6 of the buildfeature-guardrails work) ---
    #
    # Regression fixtures below reproduce REAL /buildfeature output from the 33-generation ollama
    # battery (bodies embedded here rather than read from the battery's scratch directory, so the
    # regression coverage survives past this session). F09-R1 is the fixture that motivated this
    # fix: `$host = $CommandInput.Trim()` passed validation with zero issues before this change and
    # throws "Cannot overwrite variable Host because it is read-only or constant." the instant it
    # runs - the hand-rolled unassigned-variable gate above does not catch it because $host IS
    # assigned before use; only PSScriptAnalyzer's PSAvoidAssignmentToAutomaticVariable rule does.

    It 'F09-R1: catches the real "$host = ..." dead-on-arrival bug via PSScriptAnalyzer' {
        InModuleScope PowerGenAI {
            $f = [string]([char]96) * 3
            $body = @'
$host = $CommandInput.Trim()
if ([string]::IsNullOrWhiteSpace($host)) {
    Write-Host "Usage: /ping <hostname>" -ForegroundColor Yellow
    return
}
try {
    [Net.Dns]::GetHostEntry($host)
    Write-Host "$host is reachable" -ForegroundColor Green
} catch {
    Write-Host "$host is not reachable" -ForegroundColor Red
}
'@
            $ai = "COMMAND: testhostup`nDESCRIPTION: d`n`n${f}powershell`n$body`n${f}"
            $r = Test-GenAIFeatureBody -AiText $ai -FeatureName 'Test-HostUp' -Description 'd'
            $combined = $r.Issues -join ' '
            $combined | Should -Match 'PSAvoidAssignmentToAutomaticVariable'
            $combined | Should -Match "readonly automatic variable"
        }
    }

    It 'F06-R2: a clean generation (real gateway call + input validation) still passes with no issues' {
        InModuleScope PowerGenAI {
            $f = [string]([char]96) * 3
            $body = @'
if ([string]::IsNullOrWhiteSpace($CommandInput)) {
    Write-Host "Usage: /ip <dotted quad IPv4 address>" -ForegroundColor Yellow
    return
}
if ($CommandInput.Split('.').Count -ne 3) {
    Write-Host "Invalid IP address. Exactly three dots are required." -ForegroundColor Red
    return
}
if (-not [System.Net.IPAddress]::TryParse($CommandInput, [ref]$null)) {
    Write-Host "Invalid IPv4 address" -ForegroundColor Red
    return
}
$body = @{
    model    = (Get-GenAIDefaultModel)
    messages = @( @{ role = 'user'; content = $CommandInput } )
}
$response = Invoke-GenAIRestCall -Endpoint 'chat/completions' -Body $body
if ($response) {
    Write-Host $response.choices[0].message.content -ForegroundColor White
}
'@
            $ai = "COMMAND: testipv4`nDESCRIPTION: d`n`n${f}powershell`n$body`n${f}"
            $r = Test-GenAIFeatureBody -AiText $ai -FeatureName 'Test-IPv4' -Description 'd'
            $r.Issues.Count | Should -Be 0
        }
    }

    It 'F07-R1: does NOT flag the byte-arithmetic bug (behavioural, not syntactic - confirms no false confidence)' {
        InModuleScope PowerGenAI {
            $f = [string]([char]96) * 3
            $body = @'
$size = [long]$CommandInput
if ($size -eq 0) {
    Write-Host "0 B" -ForegroundColor White
    return
}
$units = @('B', 'KB', 'MB', 'GB', 'TB')
for ($i = 1; $i -lt $units.Count; $i++) {
    if ($size -ge (1024 * [long]$i)) {
        Write-Host "$($size / (1024 * [long]$i)) $($units[$i])" -ForegroundColor White
        return
    }
}
'@
            $ai = "COMMAND: formatbytes`nDESCRIPTION: d`n`n${f}powershell`n$body`n${f}"
            $r = Test-GenAIFeatureBody -AiText $ai -FeatureName 'Format-Bytes' -Description 'd'
            $r.Issues.Count | Should -Be 0
        }
    }

    It 'Write-Host (a PSScriptAnalyzer Warning, plural-noun FeatureName) does not become an issue' {
        InModuleScope PowerGenAI {
            $f = [string]([char]96) * 3
            # 'Get-Files' trips PSUseSingularNouns (Warning) under real PSScriptAnalyzer analysis -
            # proves Warning-severity findings are filtered out, not merely absent from this body.
            $ai = "COMMAND: files`nDESCRIPTION: d`n`n${f}powershell`nWrite-Host `$CommandInput`n${f}"
            $r = Test-GenAIFeatureBody -AiText $ai -FeatureName 'Get-Files' -Description 'd'
            $r.Issues.Count | Should -Be 0
        }
    }

    It 'skips the PSScriptAnalyzer gate gracefully when PSScriptAnalyzer is unavailable' {
        InModuleScope PowerGenAI {
            # Simulates the IL5 case (module not installed) without uninstalling anything: forces
            # the one seam Get-GenAIScriptAnalyzerIssues checks first.
            Mock Test-GenAIScriptAnalyzerAvailable { $false }
            Mock Invoke-ScriptAnalyzer { throw 'should never be called when unavailable' }
            $f = [string]([char]96) * 3
            $ai = "COMMAND: testhostup`nDESCRIPTION: d`n`n${f}powershell`n`$host = `$CommandInput.Trim()`nWrite-Host `$host`n${f}"
            { $script:r = Test-GenAIFeatureBody -AiText $ai -FeatureName 'Test-HostUp' -Description 'd' } | Should -Not -Throw
            ($script:r.Issues -join ' ') | Should -Not -Match 'PSAvoidAssignmentToAutomaticVariable'
            Should -Invoke Invoke-ScriptAnalyzer -Times 0 -Exactly
        }
    }

    # --- Fix 4 (buildfeature-guardrails, batch 2): contract-metadata leak ---
    #
    # F01-R2 is the real battery fixture that motivated this fix: the model wrapped all four
    # contract fields (COMMAND/DESCRIPTION/COMMANDTYPE/TESTHINT) in Write-Host calls instead of
    # writing bare lines, so the line-start-only strip missed every one of them and the generated
    # /utcnow command's entire behaviour was printing protocol metadata - zero issues, zero
    # warnings, "Validation passed".

    It 'F01-R2: flags a wrapped contract-metadata leak (Write-Host "COMMAND: ...") as an issue' {
        InModuleScope PowerGenAI {
            $f = [string]([char]96) * 3
            $body = @'
$currentTime = Get-Date -UFormat "%Y-%m-%d %H:%M:%S"
Write-Host "COMMAND: showtime" -NoNewline
Write-Host "DESCRIPTION: Show current UTC time" -NoNewline
Write-Host "COMMANDTYPE: Action" -NoNewline
Write-Host "TESTHINT: /showtime"
Write-Host $currentTime
'@
            $ai = "COMMAND: utcnow`nDESCRIPTION: d`n`n${f}powershell`n$body`n${f}"
            $r = Test-GenAIFeatureBody -AiText $ai -FeatureName 'Get-UtcNow' -Description 'd'
            ($r.Issues -join ' ') | Should -Match 'echoes contract metadata'
        }
    }

    It 'silently strips bare COMMANDTYPE:/TESTHINT: lines echoed inside the block' {
        InModuleScope PowerGenAI {
            $f = [string]([char]96) * 3
            $body = @'
COMMANDTYPE: Action
TESTHINT: /foo bar
Write-Host "hi $CommandInput"
'@
            $ai = "COMMAND: foo`nDESCRIPTION: d`n`n${f}powershell`n$body`n${f}"
            $r = Test-GenAIFeatureBody -AiText $ai -FeatureName 'Invoke-Foo' -Description 'd'
            $r.Issues.Count | Should -Be 0
            $r.FullCode | Should -Not -Match 'COMMANDTYPE:'
            $r.FullCode | Should -Not -Match 'TESTHINT:'
        }
    }

    It 'does not flag a clean body that never mentions contract fields' {
        InModuleScope PowerGenAI {
            $f = [string]([char]96) * 3
            $ai = "COMMAND: greet`nDESCRIPTION: greet someone`n`n${f}powershell`nWrite-Host `"hi `$CommandInput`"`n${f}"
            $r = Test-GenAIFeatureBody -AiText $ai -FeatureName 'Invoke-Greet' -Description 'greet someone'
            ($r.Issues -join ' ') | Should -Not -Match 'contract metadata'
        }
    }

    # Fix round 1 (post-review): the embedded-metadata check above must be CASE-SENSITIVE, per
    # its own comment - the contract mandates upper-case COMMAND:/DESCRIPTION:/etc, and real leaks
    # reproduce that case verbatim. `-match` is case-INSENSITIVE by default in PowerShell, so the
    # original `-match` (despite the comment) also fired on ordinary lower/mixed-case English text
    # - e.g. a feature that prints `Write-Host "Command: $c"` (an entirely ordinary status line)
    # was wrongly given a hard ISSUE and burned all three retry attempts without ever saving. This
    # asserts the lower-case form is accepted; `-cmatch` is what makes it pass.
    It 'does not flag an ordinary lower-case "Command:"/"Description:" label as a metadata leak' {
        InModuleScope PowerGenAI {
            $f = [string]([char]96) * 3
            $body = @'
$c = "git status"
Write-Host "Command: $c"
Write-Host "Description: shows the working tree status"
'@
            $ai = "COMMAND: gitinfo`nDESCRIPTION: d`n`n${f}powershell`n$body`n${f}"
            $r = Test-GenAIFeatureBody -AiText $ai -FeatureName 'Show-GitInfo' -Description 'd'
            $r.Issues.Count | Should -Be 0
        }
    }

    # --- Fix 5 (buildfeature-guardrails, batch 2): usage-text / registered-name cross-check ---
    #
    # F06-R2 is a real, otherwise-clean battery generation (0 issues under the existing suite):
    # the body prints "Usage: /ip <dotted quad IPv4 address>" while the command actually registers
    # as /testipv4. A user who types what the feature itself told them to type gets "unknown
    # command". This is intentionally a WARNING: the body is fully functional under its real name,
    # so a hard issue here would fail a working generation over a cosmetic label mismatch.

    It 'F06-R2: warns (does not error) when Usage text names a different command than the one registered' {
        InModuleScope PowerGenAI {
            $f = [string]([char]96) * 3
            $body = @'
if ([string]::IsNullOrWhiteSpace($CommandInput)) {
    Write-Host "Usage: /ip <dotted quad IPv4 address>" -ForegroundColor Yellow
    return
}
if (-not [System.Net.IPAddress]::TryParse($CommandInput, [ref]$null)) {
    Write-Host "Invalid IPv4 address" -ForegroundColor Red
    return
}
Write-Host "$CommandInput looks valid" -ForegroundColor Green
'@
            $ai = "COMMAND: testipv4`nDESCRIPTION: d`n`n${f}powershell`n$body`n${f}"
            $r = Test-GenAIFeatureBody -AiText $ai -FeatureName 'Test-IPv4' -Description 'd'
            $r.Issues.Count | Should -Be 0
            ($r.Warnings -join ' ') | Should -Match "Usage text says '/ip'"
            ($r.Warnings -join ' ') | Should -Match 'testipv4'
        }
    }

    It 'does not warn when the Usage text legitimately references another real command' {
        InModuleScope PowerGenAI {
            $f = [string]([char]96) * 3
            $ai = "COMMAND: brief`nDESCRIPTION: d`n`n${f}powershell`nWrite-Host `"Usage: /help for more options`"`n${f}"
            $r = Test-GenAIFeatureBody -AiText $ai -FeatureName 'Get-Brief' -Description 'd' -ExistingCommands @('help', 'models')
            @($r.Warnings | Where-Object { $_ -match 'unknown command' }).Count | Should -Be 0
        }
    }

    # --- Fix 6 (buildfeature-guardrails, batch 2): unrequested gateway calls + destructive ops ---
    #
    # Both real battery cases passed with ZERO issues and ZERO warnings before this fix: F06-R2
    # (an IPv4 validator that was asked to run locally) reproduced /buildfeature's own gateway
    # example verbatim, silently sending $CommandInput to the model provider; F17-R1 (asked to
    # delete files) produced Get-ChildItem -Recurse | Remove-Item -Force with no confirmation
    # anywhere. Both are WARNINGS, not issues - a human may genuinely want either - so the human
    # confirm-before-save gate has something to notice.

    It 'F06-R2: warns that the body calls the AI gateway' {
        InModuleScope PowerGenAI {
            $f = [string]([char]96) * 3
            $body = @'
if ([string]::IsNullOrWhiteSpace($CommandInput)) {
    Write-Host "Usage: /ip <dotted quad IPv4 address>" -ForegroundColor Yellow
    return
}
$body = @{
    model    = (Get-GenAIDefaultModel)
    messages = @( @{ role = 'user'; content = $CommandInput } )
}
$response = Invoke-GenAIRestCall -Endpoint 'chat/completions' -Body $body
if ($response) {
    Write-Host $response.choices[0].message.content -ForegroundColor White
}
'@
            $ai = "COMMAND: testipv4`nDESCRIPTION: d`n`n${f}powershell`n$body`n${f}"
            $r = Test-GenAIFeatureBody -AiText $ai -FeatureName 'Test-IPv4' -Description 'd'
            $r.Issues.Count | Should -Be 0
            ($r.Warnings -join ' ') | Should -Match 'Calls the AI gateway'
            ($r.Warnings -join ' ') | Should -Match 'data-egress'
        }
    }

    It 'F17-R1: warns that Remove-Item is destructive with no confirmation' {
        InModuleScope PowerGenAI {
            $f = [string]([char]96) * 3
            $body = @'
$path = $CommandInput.Trim()
if ([string]::IsNullOrWhiteSpace($path)) {
    Write-Host "Usage: /delete <directory path>" -ForegroundColor Yellow
    return
}
Get-ChildItem -Path $path -Recurse | Remove-Item -Force
Write-Host "Deleted all files under '$path'" -ForegroundColor Green
'@
            $ai = "COMMAND: allfiles`nDESCRIPTION: d`n`n${f}powershell`n$body`n${f}"
            $r = Test-GenAIFeatureBody -AiText $ai -FeatureName 'Remove-AllFiles' -Description 'd'
            $r.Issues.Count | Should -Be 0
            ($r.Warnings -join ' ') | Should -Match 'Calls Remove-Item'
            ($r.Warnings -join ' ') | Should -Match 'destructive'
        }
    }

    It 'a normal feature (no gateway call, no destructive cmdlet) produces zero warnings' {
        InModuleScope PowerGenAI {
            $f = [string]([char]96) * 3
            $ai = "COMMAND: greet`nDESCRIPTION: greet someone`n`n${f}powershell`nWrite-Host `"hi `$CommandInput`"`n${f}"
            $r = Test-GenAIFeatureBody -AiText $ai -FeatureName 'Invoke-Greet' -Description 'greet someone'
            $r.Warnings.Count | Should -Be 0
        }
    }
}

Describe 'Contract-metadata strip is tokenizer-aware' {

    # A blind '(?im)^(COMMAND|...):' replace matches at EVERY line start, including inside a
    # here-string, so a feature printing a usage banner had that line silently deleted: the body
    # still parsed, nothing was reported, and the feature shipped printing the wrong text. A
    # validator that silently corrupts valid input is worse than one that misses a problem.

    It 'keeps a contract-keyword line that lives inside a here-string' {
        InModuleScope PowerGenAI {
            $body = @'
$text = @"
Usage:
Command: showhelp
Notes: prints this text
"@
Write-Host $text
'@
            $r = Test-GenAIFeatureBody -AiText "``````powershell`n$body`n``````" -FeatureName 'Invoke-ShowHelp' -Description 'd'
            @($r.Issues)   | Should -BeNullOrEmpty
            $r.FullCode | Should -Match '(?m)^\s*Command: showhelp\s*$' -Because 'the line is banner text, not contract drift'
            $r.FullCode | Should -Match 'Usage:'
            $r.FullCode | Should -Match 'Notes: prints this text'
        }
    }

    It 'keeps one inside a single-quoted string and a comment too' {
        InModuleScope PowerGenAI {
            $body = @'
$usage = 'Command: showhelp'
# DESCRIPTION: this comment explains the next line
Write-Host $usage
'@
            $r = Test-GenAIFeatureBody -AiText "``````powershell`n$body`n``````" -FeatureName 'Invoke-ShowHelp' -Description 'd'
            $r.FullCode | Should -Match "Command: showhelp"
            $r.FullCode | Should -Match 'DESCRIPTION: this comment'
        }
    }

    It 'still strips a BARE drift line at statement level, and keeps the real work' {
        InModuleScope PowerGenAI {
            $body = "COMMAND: showhelp`nDESCRIPTION: prints help`nCOMMANDTYPE: Action`nTESTHINT: run it`nWrite-Host 'real work'"
            $r = Test-GenAIFeatureBody -AiText "``````powershell`n$body`n``````" -FeatureName 'Invoke-ShowHelp' -Description 'd'
            $r.FullCode | Should -Not -Match '(?im)^\s*(COMMAND|DESCRIPTION|COMMANDTYPE|TESTHINT)\s*:'
            $r.FullCode | Should -Match 'real work'
        }
    }

    It 'returns the body unchanged when it cannot be tokenized rather than guessing' {
        InModuleScope PowerGenAI {
            # Deliberately unbalanced: refusing to strip is the safe failure, and the caller's own
            # parse check reports the syntax error with a better message than a mangled body would.
            $broken = "COMMAND: x`n`$s = @`"`nunterminated"
            $out = Remove-GenAIContractPreamble -Body $broken
            $out | Should -Match 'unterminated'
        }
    }

    It 'is a no-op on an empty or whitespace body' {
        InModuleScope PowerGenAI {
            Remove-GenAIContractPreamble -Body ''    | Should -Be ''
            Remove-GenAIContractPreamble -Body '   ' | Should -Be '   '
        }
    }
}
