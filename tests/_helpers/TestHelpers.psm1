$script:RepoRoot = (Resolve-Path (Join-Path $PSScriptRoot '..\..')).Path

function Import-PowerGenAIForTest {
    # Fresh import of the module under test, into the global session so Pester can see it.
    Import-Module (Join-Path $script:RepoRoot 'PowerGenAI.psd1') -Force -Global

    # Module load calls Import-GenAIMemoryStore, which reads the REAL per-user memory store off
    # disk (Get-GenAIAppDataRoot\Memory) and populates $script:GenAIMemory/$script:GenAIMemoryIndex.
    # That's correct product behavior but makes tests non-hermetic: on any machine (or CI runner)
    # where a real memory has been saved via /remember, tests that assume an empty standing prompt
    # start failing for reasons unrelated to their subject. Reset the cache here, in the module's
    # own scope, so every test file starts from a known-empty store regardless of what's on disk.
    # Do NOT remove this as dead code - it's the only thing keeping tests independent of
    # developer/runner state.
    InModuleScope PowerGenAI {
        $script:GenAIMemory = @()
        $script:GenAIMemoryIndex = ''
    }
}

function New-GatewayResponse {
    # Builds the OpenAI-style shape the real gateway returns: choices[0].message.content
    param([string]$Content)
    [pscustomobject]@{
        choices = @(
            [pscustomobject]@{ message = [pscustomobject]@{ content = $Content } }
        )
    }
}

Export-ModuleMember -Function Import-PowerGenAIForTest, New-GatewayResponse
