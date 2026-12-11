function Get-GenAIProviderRegistry {
    <#
    .SYNOPSIS
        The static registry of AI backends PowerGenAI can talk to.
    .DESCRIPTION
        stark (the DoD gateway, DEFAULT), ollama and openwebui (OpenAI-compatible HTTP), and
        claude (the Claude Code CLI, process kind). Entries are templates; Resolve-GenAIProvider
        materializes one with live env config. No endpoint constants exist outside this file.

        HistoryTokens is the default outbound-conversation budget for the provider, read only by
        Get-GenAIHistoryBudget. The gateway's models have large windows, and 64000 holds the
        biggest /attach (200 KB, ~50000 by the chars/4 estimate) plus a working conversation, so
        a follow-up question still has the file. Local and self-hosted backends keep 12000: an
        Ollama model's window is whatever num_ctx it was started with, often 8K or less, and it
        truncates silently from the FRONT when overrun - which loses the system prompt.
    .EXAMPLE
        (Get-GenAIProviderRegistry).ollama.ChatPath
    .NOTES
        PowerShell 7.6+. Private (not exported).
    #>
    [CmdletBinding()]
    param()
    return @{
        stark = @{
            Name = 'stark'; Kind = 'http'
            BaseUrl = 'https://api.genai.mil/v1'
            ChatPath = '/chat/completions'; ModelsPath = '/models'
            Description = 'DoD api.genai.mil gateway (default)'
            HistoryTokens = 64000
        }
        ollama = @{
            Name = 'ollama'; Kind = 'http'
            BaseUrl = 'http://localhost:11434'
            ChatPath = '/v1/chat/completions'; ModelsPath = '/v1/models'
            Description = 'Local Ollama (POWERGENAI_OLLAMA_URL overrides http://localhost:11434)'
            HistoryTokens = 12000
        }
        openwebui = @{
            Name = 'openwebui'; Kind = 'http'
            BaseUrl = $null
            ChatPath = '/api/chat/completions'; ModelsPath = '/api/models'
            Description = 'OpenWebUI (requires POWERGENAI_OPENWEBUI_URL + POWERGENAI_OPENWEBUI_KEY)'
            HistoryTokens = 12000
        }
        claude = @{
            Name = 'claude'; Kind = 'cli'
            Description = 'Claude Code CLI (claude -p; uses your logged-in CLI auth)'
        }
    }
}

function Resolve-GenAIProvider {
    <#
    .SYNOPSIS
        Validates a provider name and returns a materialized entry with live configuration.
    .DESCRIPTION
        Applies env overrides (POWERGENAI_OLLAMA_URL), enforces required config
        (POWERGENAI_OPENWEBUI_URL/KEY; the claude CLI on PATH) with actionable errors, and
        returns the provider hashtable ready for $script:genAIProvider.
    .PARAMETER Name
        stark | ollama | openwebui | claude.
    .EXAMPLE
        $script:genAIProvider = Resolve-GenAIProvider -Name 'ollama'
    .NOTES
        PowerShell 7.6+. Private (not exported).
    #>
    [CmdletBinding()]
    param([Parameter(Mandatory = $true)][string]$Name)

    $reg = Get-GenAIProviderRegistry
    $key = $Name.ToLower()
    if (-not $reg.ContainsKey($key)) {
        throw "Unknown provider '$Name'. Available: $(@($reg.Keys | Sort-Object) -join ', ')."
    }
    $p = @{} + $reg[$key]

    switch ($key) {
        'ollama' {
            if (-not [string]::IsNullOrWhiteSpace($env:POWERGENAI_OLLAMA_URL)) {
                $p.BaseUrl = $env:POWERGENAI_OLLAMA_URL.TrimEnd('/')
            }
            $p.ApiKey = 'ollama'   # required by the wire format; value ignored by Ollama
        }
        'openwebui' {
            if ([string]::IsNullOrWhiteSpace($env:POWERGENAI_OPENWEBUI_URL)) {
                throw "OpenWebUI needs POWERGENAI_OPENWEBUI_URL (e.g. http://localhost:3000)."
            }
            if ([string]::IsNullOrWhiteSpace($env:POWERGENAI_OPENWEBUI_KEY)) {
                throw "OpenWebUI needs POWERGENAI_OPENWEBUI_KEY (Settings > Account > API Keys)."
            }
            $p.BaseUrl = $env:POWERGENAI_OPENWEBUI_URL.TrimEnd('/')
            $p.ApiKey = $env:POWERGENAI_OPENWEBUI_KEY
        }
        'claude' {
            if (-not (Get-Command 'claude' -ErrorAction SilentlyContinue)) {
                throw "The claude CLI is not on PATH. Install Claude Code and log in first."
            }
        }
    }
    return $p
}

function Get-GenAIDefaultProvider {
    <#
    .SYNOPSIS
        The provider a session uses when it has not chosen one: POWERGENAI_PROVIDER, else the gateway.
    .DESCRIPTION
        The ONE reader of POWERGENAI_PROVIDER. Returns @{ Provider; Name; Error }:
        Provider is the materialized entry, or $null for the gateway (the gateway is "no provider"
        everywhere - Get-GenAIProviderRequest materializes stark on the fly); Name is what to show
        a person; Error is why the variable's value could not be used, or ''.

        A value that will not resolve (an unknown name, or a provider whose own URL/key variable is
        unset) falls back to the gateway rather than blocking the session, and Error says why so
        the caller that owns the screen can report it.

        This exists because start-up used to read the variable itself and then activate a session.
        A session with no provider of its own reset the provider to the gateway, so the variable
        was honoured for the banner and for nothing after it: the first message went to the
        gateway and failed for want of a key. Session activation now asks here instead.
    .EXAMPLE
        $script:genAIProvider = (Get-GenAIDefaultProvider).Provider
    .NOTES
        PowerShell 7.6+. Private (not exported). Reads one environment variable; no other state.
    #>
    [CmdletBinding()]
    param()
    $result = @{ Provider = $null; Name = 'stark'; Error = '' }
    if ([string]::IsNullOrWhiteSpace($env:POWERGENAI_PROVIDER)) { return $result }
    try {
        $result.Provider = Resolve-GenAIProvider -Name $env:POWERGENAI_PROVIDER
        $result.Name = [string]$result.Provider.Name
    } catch {
        $result.Error = $_.Exception.Message
    }
    return $result
}

function Get-GenAIProviderRequest {
    <#
    .SYNOPSIS
        Resolves the active provider's URI and Authorization header for a logical endpoint.
    .DESCRIPTION
        The single place request targets come from. Logical endpoints: 'chat/completions' ->
        the provider's ChatPath; 'models' -> ModelsPath. When no provider is active (classic
        module use before Start-GenAIChat), stark is materialized on the fly - preserving the
        original gateway behavior byte-for-byte, including the GENAI_API_KEY ->
        GEMINI_API_KEY -> throw key resolution.
    .PARAMETER Endpoint
        'chat/completions' or 'models'.
    .EXAMPLE
        $r = Get-GenAIProviderRequest -Endpoint 'models'
    .NOTES
        PowerShell 7.6+. Private (not exported).
    #>
    [CmdletBinding()]
    param([string]$Endpoint = 'chat/completions')

    $p = $script:genAIProvider
    if (-not $p) { $p = Resolve-GenAIProvider -Name 'stark' }
    if ($p.Kind -ne 'http') { throw "Provider '$($p.Name)' is not an HTTP provider." }

    if ($p.Name -eq 'stark') {
        $apiKey = $env:GENAI_API_KEY
        if (-not $apiKey) { $apiKey = $env:GEMINI_API_KEY }   # migration fallback to the pre-rebrand name
        if (-not $apiKey) { throw "Set GENAI_API_KEY (or legacy GEMINI_API_KEY) environment variable." }
    } else {
        $apiKey = [string]$p.ApiKey
    }

    $path = if ($Endpoint -eq 'models') { [string]$p.ModelsPath } else { [string]$p.ChatPath }
    return @{
        Uri = ([string]$p.BaseUrl) + $path
        AuthHeader = "Bearer $apiKey"
    }
}
