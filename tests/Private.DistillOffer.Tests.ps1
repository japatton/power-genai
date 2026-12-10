BeforeAll {
    Import-Module (Join-Path $PSScriptRoot '_helpers\TestHelpers.psm1') -Force -Global
    Import-PowerGenAIForTest
    $script:origNoDistill = $env:POWERGENAI_NO_DISTILL
}
AfterAll {
    if ($null -eq $script:origNoDistill) { Remove-Item Env:\POWERGENAI_NO_DISTILL -ErrorAction SilentlyContinue }
    else { $env:POWERGENAI_NO_DISTILL = $script:origNoDistill }
}

Describe 'Invoke-GenAIDistillOffer' {
    BeforeEach {
        Remove-Item Env:\POWERGENAI_NO_DISTILL -ErrorAction SilentlyContinue
        InModuleScope PowerGenAI {
            Mock Write-GenAIOutput { }
            Mock Write-Host { }
            # The gate's first real decision point (POWERGENAI_NO_DISTILL) is only reachable past the
            # "anything to distill?" guard, so every test needs a non-empty history by default. The one
            # test that exercises the empty-history guard itself overrides this back to @().
            $script:genAIChatHistory = @(@{ role = 'user'; content = 'something worth remembering' })
        }
    }

    It 'asks once and distills on yes' {
        InModuleScope PowerGenAI {
            Mock Read-GenAIPrompt { 'y' }
            Mock Invoke-GenAIMemoryDistill { 2 }
            Invoke-GenAIDistillOffer -Trigger 'compact' | Should -Be 2
            Should -Invoke Read-GenAIPrompt -Times 1
            Should -Invoke Invoke-GenAIMemoryDistill -ParameterFilter { $Trigger -eq 'compact' } -Times 1
        }
    }
    It 'names the moment in the question (<Trigger> -> "<Words>")' -ForEach @(
        @{ Trigger = 'close'; Words = 'before exiting' }
        @{ Trigger = 'compact'; Words = 'before compacting' }
    ) {
        # Regression: the prompt read "...worth remembering $when? (y/N)". '?' is a legal
        # variable-name character in PowerShell 7, so that looked up a variable called 'when?' and
        # the question was asked with the moment missing.
        InModuleScope PowerGenAI -Parameters @{ Trigger = $Trigger; Words = $Words } {
            param($Trigger, $Words)
            Mock Read-GenAIPrompt { 'n' }
            $null = Invoke-GenAIDistillOffer -Trigger $Trigger
            Should -Invoke Read-GenAIPrompt -Times 1 -Exactly -ParameterFilter { $Prompt -match ([regex]::Escape($Words) + '\? \(y/N\)') }
        }
    }
    It 'does not distill on no, and asks only once' {
        InModuleScope PowerGenAI {
            Mock Read-GenAIPrompt { 'n' }
            Mock Invoke-GenAIMemoryDistill { 5 }
            Invoke-GenAIDistillOffer -Trigger 'close' | Should -Be 0
            Should -Invoke Read-GenAIPrompt -Times 1
            Should -Not -Invoke Invoke-GenAIMemoryDistill
        }
    }
    It 'is suppressed entirely by POWERGENAI_NO_DISTILL, without prompting' {
        InModuleScope PowerGenAI {
            $env:POWERGENAI_NO_DISTILL = '1'
            Mock Read-GenAIPrompt { 'y' }
            Mock Invoke-GenAIMemoryDistill { 3 }
            Invoke-GenAIDistillOffer -Trigger 'close' | Should -Be 0
            Should -Not -Invoke Read-GenAIPrompt
            Should -Not -Invoke Invoke-GenAIMemoryDistill
        }
    }
    It 'never throws when the distiller throws, so exit can never be blocked' {
        InModuleScope PowerGenAI {
            Mock Read-GenAIPrompt { 'y' }
            Mock Invoke-GenAIMemoryDistill { throw 'boom' }
            { Invoke-GenAIDistillOffer -Trigger 'close' } | Should -Not -Throw
            Invoke-GenAIDistillOffer -Trigger 'close' | Should -Be 0
        }
    }
    It 'never throws when the prompt itself throws' {
        InModuleScope PowerGenAI {
            Mock Read-GenAIPrompt { throw 'no console' }
            Mock Invoke-GenAIMemoryDistill { 1 }
            { Invoke-GenAIDistillOffer -Trigger 'close' } | Should -Not -Throw
        }
    }
    It 'skips silently when there is no conversation to distill' {
        InModuleScope PowerGenAI {
            $script:genAIChatHistory = @()
            Mock Read-GenAIPrompt { 'y' }
            Mock Invoke-GenAIMemoryDistill { 1 }
            Invoke-GenAIDistillOffer -Trigger 'close' | Should -Be 0
            Should -Not -Invoke Read-GenAIPrompt
        }
    }

    # -- Exit is never blocked: a slow gateway must cost a bounded wait, not the session. --

    It 'bounds the model call so a stalled gateway cannot hang an exit' {
        InModuleScope PowerGenAI {
            Mock Read-GenAIPrompt { 'y' }
            Mock Invoke-GenAIMemoryDistill { 0 }
            Invoke-GenAIDistillOffer -Trigger 'close' | Out-Null
            Should -Invoke Invoke-GenAIMemoryDistill -ParameterFilter { $TimeoutSec -gt 0 } -Times 1
        }
    }
    It 'carries the bound all the way to the HTTP layer' {
        InModuleScope PowerGenAI {
            $env:GENAI_API_KEY = 'test-key'
            Mock Read-GenAIPrompt { 'y' }
            Mock Get-GenAIFastModel { 'fast-x' }
            Mock Invoke-GenAIRestCall { @{ choices = @(@{ message = @{ content = '{"candidates":[]}' } }) } }
            $script:genAIProvider = $null   # http path, not the claude shell-out
            Invoke-GenAIDistillOffer -Trigger 'close' -TimeoutSec 7 | Out-Null
            Should -Invoke Invoke-GenAIRestCall -ParameterFilter { $TimeoutSec -eq 7 } -Times 1
        }
    }
}
