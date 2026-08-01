#requires -Version 7.0
Import-Module (Join-Path $PSScriptRoot '_helpers\TestHelpers.psm1') -Force
Import-PowerGenAIForTest

Describe 'Get-GenAIEffectiveModel — display must match what is actually called' {

    AfterEach {
        InModuleScope PowerGenAI { $script:genAIProvider = $null; $script:genAIActiveModel = $null }
    }

    It 'returns the candidate unchanged under an http provider' {
        InModuleScope PowerGenAI {
            $script:genAIProvider = [pscustomobject]@{ Kind = 'http'; Name = 'stark' }
            Get-GenAIEffectiveModel -Model 'gemini-3.1-pro-preview' | Should -Be 'gemini-3.1-pro-preview'
        }
    }

    It 'rewrites a non-claude id under the cli provider — the reported bug' {
        InModuleScope PowerGenAI {
            # Reported 2026-07-31: banner and headless JSON showed 'gemini-3.1-pro-preview' while the
            # claude CLI was invoked with 'sonnet'. Display and call must now agree.
            $script:genAIProvider = [pscustomobject]@{ Kind = 'cli'; Name = 'claude' }
            $shown  = Get-GenAIEffectiveModel -Model 'gemini-3.1-pro-preview'
            $called = Resolve-GenAIClaudeModel -Candidate @($null, 'gemini-3.1-pro-preview')
            $shown | Should -Be $called
            $shown | Should -Not -Be 'gemini-3.1-pro-preview'
        }
    }

    It 'keeps a claude-family id under the cli provider' {
        InModuleScope PowerGenAI {
            $script:genAIProvider = [pscustomobject]@{ Kind = 'cli'; Name = 'claude' }
            Get-GenAIEffectiveModel -Model 'opus' | Should -Be 'opus'
        }
    }

    It 'lets the in-session /model selection outrank the parameter, as the call path does' {
        InModuleScope PowerGenAI {
            $script:genAIProvider = [pscustomobject]@{ Kind = 'http'; Name = 'stark' }
            $script:genAIActiveModel = 'chosen-by-slash-model'
            Get-GenAIEffectiveModel -Model 'ignored-parameter' | Should -Be 'chosen-by-slash-model'
        }
    }

    It 'falls back to the gateway default when nothing is set' {
        InModuleScope PowerGenAI {
            $script:genAIProvider = $null
            Get-GenAIEffectiveModel -Model '' | Should -Be (Get-GenAIDefaultModel)
        }
    }
}

Describe 'Headless failure is distinguishable from an empty answer' {

    AfterEach { $global:LASTEXITCODE = 0 }

    It 'text format: reports on the error stream and sets a non-zero exit code' {
        InModuleScope PowerGenAI {
            # Reported 2026-07-31: a failed turn wrote NOTHING to stdout in the default format, so a
            # caller could not tell "the gateway refused" from "the model had nothing to say".
            Mock Invoke-GenAIChatTurn { $null }
            $errors = @()
            $out = Invoke-GenAIHeadlessChat -Prompt 'x' -Model 'm' -OutputFormat 'text' -ErrorVariable errors -ErrorAction SilentlyContinue
            $out | Should -BeNullOrEmpty -Because 'stdout stays clean so machine consumers are unaffected'
            @($errors).Count | Should -BeGreaterThan 0 -Because 'the failure must be visible somewhere'
            "$errors" | Should -Match 'the turn failed'
            $global:LASTEXITCODE | Should -Be 1
        }
    }

    It 'text format: a SUCCESSFUL turn stays silent on the error stream and exits 0' {
        InModuleScope PowerGenAI {
            Mock Invoke-GenAIChatTurn { 'a real reply' }
            $errors = @()
            $out = Invoke-GenAIHeadlessChat -Prompt 'x' -Model 'm' -OutputFormat 'text' -ErrorVariable errors -ErrorAction SilentlyContinue
            $out | Should -Be 'a real reply'
            @($errors).Count | Should -Be 0
            $global:LASTEXITCODE | Should -Be 0
        }
    }

    It 'json format: keeps stdout parseable and does NOT duplicate the failure on stderr' {
        InModuleScope PowerGenAI {
            Mock Invoke-GenAIChatTurn { $null }
            $errors = @()
            $json = Invoke-GenAIHeadlessChat -Prompt 'x' -Model 'm' -OutputFormat 'json' -ErrorVariable errors -ErrorAction SilentlyContinue
            @($errors).Count | Should -Be 0 -Because 'json already carries ok=false; an error record would be noise for a machine consumer'
            ($json | ConvertFrom-Json).ok | Should -BeFalse
            $global:LASTEXITCODE | Should -Be 1 -Because 'the exit code means a caller need not parse to learn success'
        }
    }

    It 'json format: reports the EFFECTIVE model, not the unresolved candidate' {
        InModuleScope PowerGenAI {
            $script:genAIProvider = [pscustomobject]@{ Kind = 'cli'; Name = 'claude' }
            Mock Invoke-GenAIChatTurn { 'reply' }
            $json = Invoke-GenAIHeadlessChat -Prompt 'x' -Model 'gemini-3.1-pro-preview' -OutputFormat 'json'
            $model = ($json | ConvertFrom-Json).model
            $model | Should -Not -Be 'gemini-3.1-pro-preview' -Because 'anything logging this recorded a model that was never used'
            $model | Should -Be (Resolve-GenAIClaudeModel -Candidate @($null, 'gemini-3.1-pro-preview'))
            $script:genAIProvider = $null
        }
    }

    It 'markdown format: also reports the failure rather than returning nothing' {
        InModuleScope PowerGenAI {
            Mock Invoke-GenAIChatTurn { $null }
            $errors = @()
            $out = Invoke-GenAIHeadlessChat -Prompt 'x' -Model 'm' -OutputFormat 'markdown' -ErrorVariable errors -ErrorAction SilentlyContinue
            $out | Should -BeNullOrEmpty
            @($errors).Count | Should -BeGreaterThan 0
        }
    }
}

Describe 'Apply builds paths with the platform separator' {

    It 'does not hand-build a path with a literal backslash' {
        InModuleScope PowerGenAI {
            # Latent rather than active: Join-Path normalises it today, so this only breaks the first
            # time a consumer concatenates instead - which is exactly why it is cheap to fix now.
            $src = Get-Content -LiteralPath (Join-Path $PSScriptRoot '..\Private\Invoke-GenAIApplyFromInstruction.ps1') -Raw
            $src | Should -Not -Match "replace '/', '\\\\'"
            $src | Should -Match 'DirectorySeparatorChar'
        }
    }
}

Describe 'ConvertTo-GenAINativePath' {

    It 'converts / to the platform separator' {
        InModuleScope PowerGenAI {
            $sep = [string][IO.Path]::DirectorySeparatorChar
            ConvertTo-GenAINativePath 'src/tools/a.ps1' | Should -Be ('src' + $sep + 'tools' + $sep + 'a.ps1')
        }
    }

    It 'is a no-op on a path with no separators, and on empty input' {
        InModuleScope PowerGenAI {
            ConvertTo-GenAINativePath 'a.ps1' | Should -Be 'a.ps1'
            ConvertTo-GenAINativePath ''      | Should -Be ''
            ConvertTo-GenAINativePath $null   | Should -BeNullOrEmpty
        }
    }

    It 'produces a path that a NON-cmdlet .NET API resolves — the point of the change' {
        InModuleScope PowerGenAI {
            # The old idiom worked only because every call site fed Join-Path, whose POSIX
            # implementation normalises a literal backslash away. String concatenation, or a .NET
            # API, does not - and that is the foot-gun this removes.
            $root = Join-Path $TestDrive ([guid]::NewGuid().ToString('N').Substring(0,8))
            New-Item -ItemType Directory -Path (Join-Path $root 'sub') -Force | Out-Null
            $target = Join-Path $root 'sub' | Join-Path -ChildPath 'f.txt'
            Set-Content -LiteralPath $target -Value 'hello' -Encoding UTF8

            $concatenated = $root + [IO.Path]::DirectorySeparatorChar + (ConvertTo-GenAINativePath 'sub/f.txt')
            [System.IO.File]::ReadAllText($concatenated).Trim() | Should -Be 'hello'
        }
    }

    It 'no source file still hand-builds a path with a literal backslash' {
        InModuleScope PowerGenAI {
            # A guard, not a style rule: the idiom is correct only by accident, and it reappears
            # easily because it looks right on Windows.
            $root = Join-Path $PSScriptRoot '..'
            $hits = @(Get-ChildItem -LiteralPath (Join-Path $root 'Private'), (Join-Path $root 'Public') -Filter '*.ps1' -File |
                      Where-Object { $_.Name -ne 'ConvertTo-GenAINativePath.ps1' } |
                      Where-Object { (Get-Content -LiteralPath $_.FullName -Raw) -match "replace '/', '\\\\'" })
            @($hits).Count | Should -Be 0 -Because "these should use ConvertTo-GenAINativePath: $(($hits.Name) -join ', ')"
        }
    }
}
