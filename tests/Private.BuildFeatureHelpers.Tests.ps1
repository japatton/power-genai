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
    BeforeEach { InModuleScope PowerGenAI { $script:genAIJsonModeSupported = $false } }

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
    It 'returns empty on an ok verdict' {
        InModuleScope PowerGenAI {
            Mock Invoke-GenAIRestCall { New-GatewayResponse -Content '{"verdict":"ok","issues":[]}' }
            @(Get-GenAIFeatureCritique -Code 'Write-Host hi').Count | Should -Be 0
        }
    }
    It 'parses JSON wrapped in prose (lenient first-to-last brace)' {
        InModuleScope PowerGenAI {
            Mock Invoke-GenAIRestCall { New-GatewayResponse -Content 'Here you go: {"verdict":"revise","issues":["x"]} hope that helps' }
            @(Get-GenAIFeatureCritique -Code 'x').Count | Should -Be 1
        }
    }
    It 'swallows transport failures (advisory layer never throws)' {
        InModuleScope PowerGenAI {
            Mock Invoke-GenAIRestCall { throw '502' }
            { $script:r = @(Get-GenAIFeatureCritique -Code 'x') } | Should -Not -Throw
            $script:r.Count | Should -Be 0
        }
    }
    It 'returns empty on garbage content' {
        InModuleScope PowerGenAI {
            Mock Invoke-GenAIRestCall { New-GatewayResponse -Content 'not json at all' }
            @(Get-GenAIFeatureCritique -Code 'x').Count | Should -Be 0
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
