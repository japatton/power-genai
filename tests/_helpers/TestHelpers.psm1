$script:RepoRoot = (Resolve-Path (Join-Path $PSScriptRoot '..\..')).Path

function Import-PowerGenAIForTest {
    # Fresh import of the module under test, into the global session so Pester can see it.
    Import-Module (Join-Path $script:RepoRoot 'PowerGenAI.psd1') -Force -Global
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
