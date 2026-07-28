BeforeAll {
    Import-Module (Join-Path $PSScriptRoot '_helpers\TestHelpers.psm1') -Force -Global
    Import-PowerGenAIForTest
}

Describe 'Get-GenAIFastModel' {
    It 'returns GENAI_FAST_MODEL when set' {
        InModuleScope PowerGenAI {
            $saved = $env:GENAI_FAST_MODEL
            try {
                $env:GENAI_FAST_MODEL = 'gemini-3.5-fast'
                Get-GenAIFastModel | Should -Be 'gemini-3.5-fast'
            } finally {
                if ($null -eq $saved) { Remove-Item Env:\GENAI_FAST_MODEL -ErrorAction SilentlyContinue }
                else { $env:GENAI_FAST_MODEL = $saved }
            }
        }
    }
    It 'falls back to the default model when unset' {
        InModuleScope PowerGenAI {
            $saved = $env:GENAI_FAST_MODEL
            try {
                Remove-Item Env:\GENAI_FAST_MODEL -ErrorAction SilentlyContinue
                Mock Get-GenAIDefaultModel { 'default-model' }
                Get-GenAIFastModel | Should -Be 'default-model'
            } finally {
                if ($null -ne $saved) { $env:GENAI_FAST_MODEL = $saved }
            }
        }
    }
    It 'falls back when the env var is whitespace-only' {
        InModuleScope PowerGenAI {
            $saved = $env:GENAI_FAST_MODEL
            try {
                $env:GENAI_FAST_MODEL = '   '
                Mock Get-GenAIDefaultModel { 'default-model' }
                Get-GenAIFastModel | Should -Be 'default-model'
            } finally {
                if ($null -eq $saved) { Remove-Item Env:\GENAI_FAST_MODEL -ErrorAction SilentlyContinue }
                else { $env:GENAI_FAST_MODEL = $saved }
            }
        }
    }
}

Describe 'Get-GenAIGatewayErrorHint' {
    It 'maps the documented STARK status codes to hints' {
        InModuleScope PowerGenAI {
            (Get-GenAIGatewayErrorHint -StatusCode 400).Hint | Should -Match 'rejected'
            (Get-GenAIGatewayErrorHint -StatusCode 401).Hint | Should -Match 'auth'
            (Get-GenAIGatewayErrorHint -StatusCode 403).Hint | Should -Match 'scope'
            (Get-GenAIGatewayErrorHint -StatusCode 404).Hint | Should -Match 'model'
            (Get-GenAIGatewayErrorHint -StatusCode 429).Hint | Should -Match 'rate'
            (Get-GenAIGatewayErrorHint -StatusCode 502).Hint | Should -Match 'upstream'
        }
    }
    It 'returns the message for an unknown status' {
        InModuleScope PowerGenAI {
            $h = Get-GenAIGatewayErrorHint -StatusCode 0 -Message 'kaboom'
            $h.Hint | Should -Match 'kaboom'
        }
    }
    It 'parses Retry-After on 429 and caps it at 30' {
        InModuleScope PowerGenAI {
            (Get-GenAIGatewayErrorHint -StatusCode 429 -Headers @{ 'Retry-After' = '7' }).RetryAfterSeconds | Should -Be 7
            (Get-GenAIGatewayErrorHint -StatusCode 429 -Headers @{ 'Retry-After' = '120' }).RetryAfterSeconds | Should -Be 30
            (Get-GenAIGatewayErrorHint -StatusCode 429).RetryAfterSeconds | Should -Be 0
        }
    }
    It 'extracts status and Retry-After from a WebException-shaped error record' {
        InModuleScope PowerGenAI {
            $resp = [pscustomobject]@{ StatusCode = 429; Headers = @{ 'Retry-After' = '7' } }
            $ex = [System.Exception]::new('429 too many') | Add-Member -NotePropertyName Response -NotePropertyValue $resp -PassThru
            $rec = [System.Management.Automation.ErrorRecord]::new($ex, 'id', 'NotSpecified', $null)
            $h = Get-GenAIGatewayErrorHint -ErrorRecord $rec
            $h.Status | Should -Be 429
            $h.RetryAfterSeconds | Should -Be 7
        }
    }
    It 'extracts status and Retry-After from an HttpResponseException-shaped error record (PS7 Invoke-RestMethod)' {
        InModuleScope PowerGenAI {
            $headers = [pscustomobject]@{ RetryAfter = [pscustomobject]@{ Delta = [timespan]::FromSeconds(9) } }
            $resp = [pscustomobject]@{ StatusCode = 429; Headers = $headers }
            $ex = [System.Exception]::new('Response status code does not indicate success: 429') | Add-Member -NotePropertyName Response -NotePropertyValue $resp -PassThru
            $rec = [System.Management.Automation.ErrorRecord]::new($ex, 'id', 'NotSpecified', $null)
            $h = Get-GenAIGatewayErrorHint -ErrorRecord $rec
            $h.Status | Should -Be 429
            $h.RetryAfterSeconds | Should -Be 9
        }
    }
    It 'degrades to the message when the exception has no response' {
        InModuleScope PowerGenAI {
            $ex = [System.Exception]::new('plain transport boom')
            $rec = [System.Management.Automation.ErrorRecord]::new($ex, 'id', 'NotSpecified', $null)
            (Get-GenAIGatewayErrorHint -ErrorRecord $rec).Hint | Should -Match 'plain transport boom'
        }
    }
}

Describe 'Test-GenAIJsonModeSupport' {
    BeforeEach { InModuleScope PowerGenAI { $script:genAIJsonModeSupported = $null } }

    It 'returns true when the probe reply parses as JSON, and sends the right knobs' {
        InModuleScope PowerGenAI {
            Mock Invoke-GenAIRestCall { New-GatewayResponse -Content '{"ok":true}' }
            Test-GenAIJsonModeSupport | Should -BeTrue
            Should -Invoke Invoke-GenAIRestCall -Times 1 -Exactly -ParameterFilter {
                $Body.response_format.type -eq 'json_object' -and
                $Body.temperature -eq 0 -and $Body.max_tokens -eq 50
            }
        }
    }
    It 'returns false when the gateway throws (e.g. 400/502)' {
        InModuleScope PowerGenAI {
            Mock Invoke-GenAIRestCall { throw 'Bad Request' }
            Test-GenAIJsonModeSupport | Should -BeFalse
        }
    }
    It 'returns false when the reply is not JSON' {
        InModuleScope PowerGenAI {
            Mock Invoke-GenAIRestCall { New-GatewayResponse -Content 'sure! here is JSON: nope' }
            Test-GenAIJsonModeSupport | Should -BeFalse
            $script:genAIJsonModeSupported | Should -BeFalse
        }
    }
    It 'caches the result for the session and -Force re-probes' {
        InModuleScope PowerGenAI {
            Mock Invoke-GenAIRestCall { New-GatewayResponse -Content '{"ok":true}' }
            Test-GenAIJsonModeSupport | Should -BeTrue
            Test-GenAIJsonModeSupport | Should -BeTrue
            Should -Invoke Invoke-GenAIRestCall -Times 1 -Exactly
            Test-GenAIJsonModeSupport -Force | Should -BeTrue
            Should -Invoke Invoke-GenAIRestCall -Times 2 -Exactly
        }
    }
}

Describe 'Get-GenAIFeatureCritique' {
    # $script:genAICritiqueFailed persists across It blocks (it is module -not test- scoped state,
    # by design - see the function's own comment-based help). Reset it to a sentinel BEFORE each
    # test and, in the assertions below, POISON it to the opposite of what the test expects right
    # before calling the function: otherwise a leftover value from a PRECEDING It block can make a
    # broken implementation pass by accident (a real regression caught during review: without the
    # poisoning, removing the success-path reset entirely still passed every one of these tests
    # because each one inherited the previous test's leftover value).
    BeforeEach { InModuleScope PowerGenAI { $script:genAIJsonModeSupported = $false; $script:genAICritiqueFailed = $null } }

    It 'returns the issues array on a revise verdict, using the fast model' {
        InModuleScope PowerGenAI {
            Mock Get-GenAIFastModel { 'fast-model' }
            Mock Invoke-GenAIRestCall { New-GatewayResponse -Content '{"verdict":"revise","issues":["Get-Florp does not exist"]}' }
            $r = @(Get-GenAIFeatureCritique -Code 'Get-Florp')
            $r.Count | Should -Be 1
            $r[0] | Should -Match 'Get-Florp'
            # Critique delegates to Invoke-GenAIBuildCall which forwards to Invoke-GenAIRestCall
            # with model/temperature/max_tokens (no response_format - Invoke-GenAIBuildCall is format-agnostic).
            Should -Invoke Invoke-GenAIRestCall -Times 1 -Exactly -ParameterFilter { $Body.model -eq 'fast-model' -and $Body.temperature -eq 0.2 -and $Body.max_tokens -eq 1000 -and @($Body.messages).Count -eq 2 }
        }
    }
    It 'returns empty on an ok verdict, and marks the side channel as NOT failed (a real review ran)' {
        InModuleScope PowerGenAI {
            # Poison the channel to $true first: if the success path ever stopped setting it back
            # to $false, this proves it (a stale $null would otherwise read as falsy by accident
            # and let a broken implementation pass this assertion).
            $script:genAICritiqueFailed = $true
            Mock Invoke-GenAIRestCall { New-GatewayResponse -Content '{"verdict":"ok","issues":[]}' }
            @(Get-GenAIFeatureCritique -Code 'Write-Host hi').Count | Should -Be 0
            $script:genAICritiqueFailed | Should -Be $false
        }
    }
    It 'parses JSON wrapped in prose (lenient first-to-last brace)' {
        InModuleScope PowerGenAI {
            Mock Invoke-GenAIRestCall { New-GatewayResponse -Content 'Here you go: {"verdict":"revise","issues":["x"]} hope that helps' }
            @(Get-GenAIFeatureCritique -Code 'x').Count | Should -Be 1
        }
    }
    It 'swallows transport failures (advisory layer never throws) and marks the side channel as failed' {
        InModuleScope PowerGenAI {
            # Poison to $false first (the opposite of what this test expects) so a broken
            # implementation that never sets the channel cannot pass by inheriting state.
            $script:genAICritiqueFailed = $false
            Mock Invoke-GenAIRestCall { throw '502' }
            { $script:r = @(Get-GenAIFeatureCritique -Code 'x') } | Should -Not -Throw
            $script:r.Count | Should -Be 0
            $script:genAICritiqueFailed | Should -Be $true
        }
    }
    It 'returns empty on garbage content, and marks the side channel as failed (no verdict was ever parsed)' {
        InModuleScope PowerGenAI {
            $script:genAICritiqueFailed = $false
            Mock Invoke-GenAIRestCall { New-GatewayResponse -Content 'not json at all' }
            @(Get-GenAIFeatureCritique -Code 'x').Count | Should -Be 0
            $script:genAICritiqueFailed | Should -Be $true
        }
    }
    It 'does not add response_format (Invoke-GenAIBuildCall is format-agnostic)' {
        InModuleScope PowerGenAI {
            $script:genAIJsonModeSupported = $true
            Mock Invoke-GenAIRestCall { New-GatewayResponse -Content '{"verdict":"ok","issues":[]}' }
            @(Get-GenAIFeatureCritique -Code 'Write-Host hi').Count | Should -Be 0
            Should -Invoke Invoke-GenAIRestCall -Times 1 -Exactly -ParameterFilter { $null -eq $Body.response_format }
        }
    }
    It 'resets a stale $false side channel back to failed on a subsequent call that throws' {
        # Guards against the side channel leaking a PREVIOUS call's success across calls (the
        # exact bug shape this mechanism exists to avoid: a stale "did run" reading masking a
        # later real failure, e.g. across /buildfeature's critique-then-one-revision round trip).
        InModuleScope PowerGenAI {
            Mock Invoke-GenAIRestCall { New-GatewayResponse -Content '{"verdict":"ok","issues":[]}' }
            @(Get-GenAIFeatureCritique -Code 'Write-Host hi') | Out-Null
            $script:genAICritiqueFailed | Should -BeFalse

            Mock Invoke-GenAIRestCall { throw '502' }
            @(Get-GenAIFeatureCritique -Code 'Write-Host hi') | Out-Null
            $script:genAICritiqueFailed | Should -BeTrue
        }
    }
}

Describe 'Get-GenAIDiffPreview' {
    It 'marks removed lines with - and added lines with +' {
        InModuleScope PowerGenAI {
            $old = "alpha`nbeta`ngamma"
            $new = "alpha`nBETA2`ngamma"
            $d = @(Get-GenAIDiffPreview -OldText $old -NewText $new)
            ($d -join "`n") | Should -Match '\- beta'
            ($d -join "`n") | Should -Match '\+ BETA2'
        }
    }
    It 'returns empty for identical text' {
        InModuleScope PowerGenAI {
            @(Get-GenAIDiffPreview -OldText "same`nlines" -NewText "same`nlines").Count | Should -Be 0
        }
    }
    It 'caps output and reports the overflow count' {
        InModuleScope PowerGenAI {
            $old = (1..60 | ForEach-Object { "old$_" }) -join "`n"
            $new = (1..60 | ForEach-Object { "new$_" }) -join "`n"
            $d = @(Get-GenAIDiffPreview -OldText $old -NewText $new -MaxLines 10)
            $d.Count | Should -Be 11
            $d[-1] | Should -Match 'more changed lines'
        }
    }
    It 'detects case-only line changes (case-sensitive compare)' {
        InModuleScope PowerGenAI {
            $d = @(Get-GenAIDiffPreview -OldText "alpha`nbeta" -NewText "alpha`nBeta")
            ($d -join "`n") | Should -Match '\- beta'
            ($d -join "`n") | Should -Match '\+ Beta'
        }
    }
    It 'normalizes CRLF input before comparing' {
        InModuleScope PowerGenAI {
            $d = @(Get-GenAIDiffPreview -OldText "a`r`nb" -NewText "a`nb")
            $d.Count | Should -Be 0
        }
    }
}

Describe 'Test-GenAIScriptAnalyzerAvailable' {
    It 'returns true when Invoke-ScriptAnalyzer resolves' {
        InModuleScope PowerGenAI {
            Test-GenAIScriptAnalyzerAvailable | Should -BeTrue
        }
    }
    It 'returns false (never throws) when Invoke-ScriptAnalyzer cannot be resolved' {
        InModuleScope PowerGenAI {
            # Simulates the IL5 case (PSScriptAnalyzer not installed) WITHOUT uninstalling it:
            # Get-Command is the only call this function makes, so mocking it here is a safe,
            # narrowly-scoped stand-in for "the module is absent" - it does not touch any other
            # Get-Command call in the suite (Pester mocks are cleaned up after this It).
            Mock Get-Command { $null }
            { $script:r = Test-GenAIScriptAnalyzerAvailable } | Should -Not -Throw
            $script:r | Should -BeFalse
        }
    }
}

Describe 'Get-GenAIScriptAnalyzerIssues' {
    It 'turns an Error-severity finding into an issue' {
        InModuleScope PowerGenAI {
            Mock Invoke-ScriptAnalyzer {
                [pscustomobject]@{ RuleName = 'PSAvoidAssignmentToAutomaticVariable'; Severity = 'Error'; Message = "The Variable 'host' cannot be assigned since it is a readonly automatic variable that is built into PowerShell, please use a different name." }
            }
            $r = @(Get-GenAIScriptAnalyzerIssues -Code 'irrelevant, Invoke-ScriptAnalyzer is mocked')
            $r.Count | Should -Be 1
            $r[0] | Should -Match 'PSAvoidAssignmentToAutomaticVariable'
            $r[0] | Should -Match "readonly automatic variable"
        }
    }
    It 'does not turn a Warning-severity finding into an issue' {
        InModuleScope PowerGenAI {
            Mock Invoke-ScriptAnalyzer {
                [pscustomobject]@{ RuleName = 'PSAvoidUsingWriteHost'; Severity = 'Warning'; Message = 'File writes output using Write-Host.' }
            }
            @(Get-GenAIScriptAnalyzerIssues -Code 'irrelevant, Invoke-ScriptAnalyzer is mocked').Count | Should -Be 0
        }
    }
    It 'returns only the Error findings out of a mixed result set' {
        InModuleScope PowerGenAI {
            Mock Invoke-ScriptAnalyzer {
                @(
                    [pscustomobject]@{ RuleName = 'PSAvoidUsingWriteHost'; Severity = 'Warning'; Message = 'warn 1' }
                    [pscustomobject]@{ RuleName = 'PSAvoidAssignmentToAutomaticVariable'; Severity = 'Error'; Message = 'err 1' }
                    [pscustomobject]@{ RuleName = 'PSUseSingularNouns'; Severity = 'Warning'; Message = 'warn 2' }
                )
            }
            $r = @(Get-GenAIScriptAnalyzerIssues -Code 'irrelevant, Invoke-ScriptAnalyzer is mocked')
            $r.Count | Should -Be 1
            $r[0] | Should -Match 'err 1'
        }
    }
    It 'skips the check entirely (no call, no issues) when PSScriptAnalyzer is unavailable' {
        InModuleScope PowerGenAI {
            Mock Test-GenAIScriptAnalyzerAvailable { $false }
            Mock Invoke-ScriptAnalyzer { throw 'should never be called' }
            @(Get-GenAIScriptAnalyzerIssues -Code 'x').Count | Should -Be 0
            Should -Invoke Invoke-ScriptAnalyzer -Times 0 -Exactly
        }
    }
    It 'swallows an analyzer failure and returns no issues (never throws)' {
        InModuleScope PowerGenAI {
            Mock Invoke-ScriptAnalyzer { throw 'PSScriptAnalyzer exploded' }
            { $script:r = @(Get-GenAIScriptAnalyzerIssues -Code 'x') } | Should -Not -Throw
            $script:r.Count | Should -Be 0
        }
    }
    It 'catches the real $host automatic-variable assignment via the real PSScriptAnalyzer (no mocks)' {
        InModuleScope PowerGenAI {
            $code = @'
function global:Test-HostUp {
    param([string]$CommandInput)
$host = $CommandInput.Trim()
Write-Host $host
}
'@
            $r = @(Get-GenAIScriptAnalyzerIssues -Code $code)
            $r.Count | Should -BeGreaterThan 0
            ($r -join ' ') | Should -Match 'PSAvoidAssignmentToAutomaticVariable'
        }
    }
}
