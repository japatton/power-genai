# Multi-Provider Backends Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Per `docs/superpowers/specs/2026-06-12-providers-design.md`: provider registry (STARK byte-identical default; Ollama; OpenWebUI; Claude CLI), generalized HTTP path, CLI-kind turn, `/provider`, per-provider `/models`, buildfeature guard.

**Architecture:** Registry + request-resolution helper first (T1), HTTP call-site adoption with byte-identity pins (T2), the Claude CLI turn behind a mockable process wrapper (T3), chat-turn routing + header (T4), commands + init (T5), docs + CI (T6).

**Tech Stack:** PowerShell 7.6, Pester 5. Tests NEVER hit the network or spawn the real `claude`.

**Conventions binding every task:**
- Interactive shell is 5.1; module imports ONLY under pwsh. Pester via: `pwsh -NoProfile -Command "Set-Location 'C:\Users\jason\code\power-genai'; Import-Module Pester -MinimumVersion 5.0; Invoke-Pester -Path ./tests/<file> -Output Detailed"`. `./build.ps1` self-re-execs.
- New files ASCII; existing files may carry BOMs — edit text only. CBH with `.NOTES PowerShell 7.6+.` If an anchor mismatches, STOP and report BLOCKED quoting what you found.
- Commit per task with the message given.

---

### Task 1: Provider registry + resolution (`Get-GenAIProviderRegistry.ps1`)

**Files:**
- Create: `Private/Get-GenAIProviderRegistry.ps1` (three functions)
- Test: `tests/Private.Providers.Tests.ps1` (new)

- [ ] **Step 1: Failing tests** — create `tests/Private.Providers.Tests.ps1`:

```powershell
BeforeAll {
    Import-Module (Join-Path $PSScriptRoot '_helpers\TestHelpers.psm1') -Force -Global
    Import-PowerGenAIForTest
}

Describe 'Get-GenAIProviderRegistry / Resolve-GenAIProvider' {
    BeforeEach {
        InModuleScope PowerGenAI {
            $script:savedPEnv = @{
                OURL = $env:POWERGENAI_OLLAMA_URL; WURL = $env:POWERGENAI_OPENWEBUI_URL
                WKEY = $env:POWERGENAI_OPENWEBUI_KEY; GK = $env:GENAI_API_KEY
            }
            $env:POWERGENAI_OLLAMA_URL = $null; $env:POWERGENAI_OPENWEBUI_URL = $null
            $env:POWERGENAI_OPENWEBUI_KEY = $null
            if (-not $env:GENAI_API_KEY) { $env:GENAI_API_KEY = 'test-key' }
        }
    }
    AfterEach {
        InModuleScope PowerGenAI {
            $env:POWERGENAI_OLLAMA_URL = $script:savedPEnv.OURL
            $env:POWERGENAI_OPENWEBUI_URL = $script:savedPEnv.WURL
            $env:POWERGENAI_OPENWEBUI_KEY = $script:savedPEnv.WKEY
            $env:GENAI_API_KEY = $script:savedPEnv.GK
        }
    }
    It 'registers the four providers with the right kinds' {
        InModuleScope PowerGenAI {
            $reg = Get-GenAIProviderRegistry
            @($reg.Keys) | Sort-Object | Should -Be @('claude', 'ollama', 'openwebui', 'stark')
            $reg.stark.Kind | Should -Be 'http'
            $reg.claude.Kind | Should -Be 'cli'
        }
    }
    It 'resolves stark with the gateway base and standard paths' {
        InModuleScope PowerGenAI {
            $p = Resolve-GenAIProvider -Name 'stark'
            $p.BaseUrl | Should -Be 'https://api.genai.mil/v1'
            $p.ChatPath | Should -Be '/chat/completions'
            $p.ModelsPath | Should -Be '/models'
        }
    }
    It 'resolves ollama with the default localhost base and env override' {
        InModuleScope PowerGenAI {
            (Resolve-GenAIProvider -Name 'ollama').BaseUrl | Should -Be 'http://localhost:11434'
            $env:POWERGENAI_OLLAMA_URL = 'http://box:11434'
            (Resolve-GenAIProvider -Name 'ollama').BaseUrl | Should -Be 'http://box:11434'
            (Resolve-GenAIProvider -Name 'ollama').ChatPath | Should -Be '/v1/chat/completions'
        }
    }
    It 'openwebui requires url and key env vars with actionable errors' {
        InModuleScope PowerGenAI {
            { Resolve-GenAIProvider -Name 'openwebui' } | Should -Throw '*POWERGENAI_OPENWEBUI_URL*'
            $env:POWERGENAI_OPENWEBUI_URL = 'https://chat.example'
            { Resolve-GenAIProvider -Name 'openwebui' } | Should -Throw '*POWERGENAI_OPENWEBUI_KEY*'
            $env:POWERGENAI_OPENWEBUI_KEY = 'sk-abc'
            $p = Resolve-GenAIProvider -Name 'openwebui'
            $p.ChatPath | Should -Be '/api/chat/completions'
            $p.ModelsPath | Should -Be '/api/models'
        }
    }
    It 'claude requires the CLI on PATH' {
        InModuleScope PowerGenAI {
            Mock Get-Command { $null } -ParameterFilter { $Name -eq 'claude' }
            { Resolve-GenAIProvider -Name 'claude' } | Should -Throw '*claude*'
        }
    }
    It 'rejects unknown provider names' {
        InModuleScope PowerGenAI {
            { Resolve-GenAIProvider -Name 'skynet' } | Should -Throw '*Unknown provider*'
        }
    }
}

Describe 'Get-GenAIProviderRequest' {
    BeforeEach {
        InModuleScope PowerGenAI {
            $script:savedKey = $env:GENAI_API_KEY
            $env:GENAI_API_KEY = 'test-key'
            $script:genAIProvider = $null
        }
    }
    AfterEach {
        InModuleScope PowerGenAI {
            $env:GENAI_API_KEY = $script:savedKey
            $script:genAIProvider = $null
        }
    }
    It 'defaults to stark when no provider is active (byte-identity)' {
        InModuleScope PowerGenAI {
            $r = Get-GenAIProviderRequest -Endpoint 'chat/completions'
            $r.Uri | Should -Be 'https://api.genai.mil/v1/chat/completions'
            $r.AuthHeader | Should -Be 'Bearer test-key'
        }
    }
    It 'maps the logical models endpoint per provider' {
        InModuleScope PowerGenAI {
            $script:genAIProvider = Resolve-GenAIProvider -Name 'ollama'
            $r = Get-GenAIProviderRequest -Endpoint 'models'
            $r.Uri | Should -Be 'http://localhost:11434/v1/models'
            $r.AuthHeader | Should -Be 'Bearer ollama'
        }
    }
    It 'falls back to the legacy GEMINI_API_KEY for stark' {
        InModuleScope PowerGenAI {
            $env:GENAI_API_KEY = $null
            $script:savedLegacy = $env:GEMINI_API_KEY
            $env:GEMINI_API_KEY = 'legacy-key'
            try {
                (Get-GenAIProviderRequest -Endpoint 'models').AuthHeader | Should -Be 'Bearer legacy-key'
            } finally { $env:GEMINI_API_KEY = $script:savedLegacy }
        }
    }
}
```

- [ ] **Step 2: Verify failure.**

- [ ] **Step 3: Implement** — create `Private/Get-GenAIProviderRegistry.ps1`:

```powershell
function Get-GenAIProviderRegistry {
    <#
    .SYNOPSIS
        The static registry of AI backends PowerGenAI can talk to.
    .DESCRIPTION
        stark (the DoD gateway, DEFAULT), ollama and openwebui (OpenAI-compatible HTTP), and
        claude (the Claude Code CLI, process kind). Entries are templates; Resolve-GenAIProvider
        materializes one with live env config. No endpoint constants exist outside this file.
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
        }
        ollama = @{
            Name = 'ollama'; Kind = 'http'
            BaseUrl = 'http://localhost:11434'
            ChatPath = '/v1/chat/completions'; ModelsPath = '/v1/models'
            Description = 'Local Ollama (POWERGENAI_OLLAMA_URL overrides http://localhost:11434)'
        }
        openwebui = @{
            Name = 'openwebui'; Kind = 'http'
            BaseUrl = $null
            ChatPath = '/api/chat/completions'; ModelsPath = '/api/models'
            Description = 'OpenWebUI (requires POWERGENAI_OPENWEBUI_URL + POWERGENAI_OPENWEBUI_KEY)'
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
```

- [ ] **Step 4: Verify pass (9/9).**

- [ ] **Step 5: Commit**
```powershell
git add Private/Get-GenAIProviderRegistry.ps1 tests/Private.Providers.Tests.ps1
git commit -m "feat: provider registry, resolution, request mapping (stark/ollama/openwebui/claude)"
```

---

### Task 2: HTTP call sites adopt the provider request (STARK byte-identical)

**Files:**
- Modify: `Private/Invoke-GenAIRestCall.ps1`, `Private/Invoke-GenAIStreamCall.ps1`
- Test: append to `tests/Private.Providers.Tests.ps1`

- [ ] **Step 1: Append failing tests:**

```powershell
Describe 'HTTP call sites resolve through the provider layer' {
    BeforeEach {
        InModuleScope PowerGenAI {
            $script:savedKey2 = $env:GENAI_API_KEY
            $env:GENAI_API_KEY = 'test-key'
            $script:genAIProvider = $null
        }
    }
    AfterEach {
        InModuleScope PowerGenAI {
            $env:GENAI_API_KEY = $script:savedKey2
            $script:genAIProvider = $null
        }
    }
    It 'Invoke-GenAIRestCall hits the stark gateway exactly as before (byte-identity)' {
        InModuleScope PowerGenAI {
            Mock Invoke-RestMethod { @{ ok = $true } }
            [void](Invoke-GenAIRestCall -Endpoint 'chat/completions' -Body @{ model = 'm'; messages = @() })
            Should -Invoke Invoke-RestMethod -Times 1 -Exactly -ParameterFilter {
                $Uri -eq 'https://api.genai.mil/v1/chat/completions' -and
                $Headers.Authorization -eq 'Bearer test-key'
            }
        }
    }
    It 'Invoke-GenAIRestCall targets ollama when active' {
        InModuleScope PowerGenAI {
            $script:genAIProvider = Resolve-GenAIProvider -Name 'ollama'
            Mock Invoke-RestMethod { @{ ok = $true } }
            [void](Invoke-GenAIRestCall -Endpoint 'models' -Method 'Get')
            Should -Invoke Invoke-RestMethod -Times 1 -Exactly -ParameterFilter {
                $Uri -eq 'http://localhost:11434/v1/models' -and
                $Headers.Authorization -eq 'Bearer ollama'
            }
        }
    }
    It 'Invoke-GenAIRestCall targets openwebui paths when active' {
        InModuleScope PowerGenAI {
            $env:POWERGENAI_OPENWEBUI_URL = 'https://chat.example'
            $env:POWERGENAI_OPENWEBUI_KEY = 'sk-abc'
            try {
                $script:genAIProvider = Resolve-GenAIProvider -Name 'openwebui'
                Mock Invoke-RestMethod { @{ ok = $true } }
                [void](Invoke-GenAIRestCall -Endpoint 'chat/completions' -Body @{ model = 'm'; messages = @() })
                Should -Invoke Invoke-RestMethod -Times 1 -Exactly -ParameterFilter {
                    $Uri -eq 'https://chat.example/api/chat/completions' -and
                    $Headers.Authorization -eq 'Bearer sk-abc'
                }
            } finally {
                $env:POWERGENAI_OPENWEBUI_URL = $null
                $env:POWERGENAI_OPENWEBUI_KEY = $null
            }
        }
    }
    It 'stark key-missing error message is unchanged' {
        InModuleScope PowerGenAI {
            $env:GENAI_API_KEY = $null
            $script:savedLegacy2 = $env:GEMINI_API_KEY
            $env:GEMINI_API_KEY = $null
            try {
                { Invoke-GenAIRestCall -Endpoint 'models' -Method 'Get' } | Should -Throw '*GENAI_API_KEY*'
            } finally { $env:GEMINI_API_KEY = $script:savedLegacy2 }
        }
    }
}
```

- [ ] **Step 2: Verify red** (the ollama/openwebui tests fail: hardcoded URL).

- [ ] **Step 3a: Invoke-GenAIRestCall** — replace (exact anchor):

```powershell
    param ([string]$Endpoint = "chat/completions", [string]$Method = "Post", [hashtable]$Body)
    $apiKey = $env:GENAI_API_KEY
    if (-not $apiKey) { $apiKey = $env:GEMINI_API_KEY }   # migration fallback to the pre-rebrand name
    if (-not $apiKey) { throw "Set GENAI_API_KEY (or legacy GEMINI_API_KEY) environment variable." }

    $uri = "https://api.genai.mil/v1/$Endpoint"
    $headers = @{ "Authorization" = "Bearer $apiKey"; "Content-Type" = "application/json" }
```
with:
```powershell
    param ([string]$Endpoint = "chat/completions", [string]$Method = "Post", [hashtable]$Body)
    $req = Get-GenAIProviderRequest -Endpoint $Endpoint
    $uri = $req.Uri
    $headers = @{ "Authorization" = $req.AuthHeader; "Content-Type" = "application/json" }
```
Also update the CBH .DESCRIPTION first sentence to: `The single HTTP choke point for all AI calls in PowerGenAI - the target and auth come from the active provider (stark gateway by default; see Get-GenAIProviderRegistry).`

- [ ] **Step 3b: Invoke-GenAIStreamCall** — replace (exact anchor):
```powershell
    $apiKey = $env:GENAI_API_KEY
    if (-not $apiKey) { $apiKey = $env:GEMINI_API_KEY }
    if (-not $apiKey) { throw "Set GENAI_API_KEY (or legacy GEMINI_API_KEY) environment variable." }
```
with:
```powershell
    $provReq = Get-GenAIProviderRequest -Endpoint $Endpoint
```
and replace:
```powershell
    $uri = "https://api.genai.mil/v1/$Endpoint"
```
with:
```powershell
    $uri = $provReq.Uri
```
and replace:
```powershell
    $req.Headers.Add('Authorization', "Bearer $apiKey")
```
with:
```powershell
    $req.Headers.Add('Authorization', $provReq.AuthHeader)
```

- [ ] **Step 4: Verify** — appended tests 4/4; then the FULL suite `./build.ps1 -Task Test` (every existing gateway-mocking test must pass unchanged — they mock Invoke-RestMethod/Invoke-GenAIStreamCall above this layer; expect 323 = 310 + 13 new from T1+T2).

- [ ] **Step 5: Commit**
```powershell
git add Private/Invoke-GenAIRestCall.ps1 Private/Invoke-GenAIStreamCall.ps1 tests/Private.Providers.Tests.ps1
git commit -m "feat: HTTP call sites resolve URI/auth via the provider layer"
```

---

### Task 3: Claude CLI provider (process wrapper + session-threaded turn)

**Files:**
- Create: `Private/Invoke-GenAIClaudeCliProcess.ps1`, `Private/Invoke-GenAIClaudeTurn.ps1`
- Test: `tests/Private.ClaudeTurn.Tests.ps1` (new)

- [ ] **Step 1: Failing tests** — create `tests/Private.ClaudeTurn.Tests.ps1`:

```powershell
BeforeAll {
    Import-Module (Join-Path $PSScriptRoot '_helpers\TestHelpers.psm1') -Force -Global
    Import-PowerGenAIForTest
}

Describe 'Invoke-GenAIClaudeTurn' {
    BeforeEach {
        InModuleScope PowerGenAI {
            $script:genAIClaudeSessionId = $null
            $script:genAIChatHistory = @()
            $script:genAIActiveModel = 'sonnet'
            $script:genAILastUsage = $null
            $script:okJson = @{
                type = 'result'; is_error = $false; result = 'Hello from Claude'
                session_id = 'sess-123'
                usage = @{ input_tokens = 100; output_tokens = 20 }
                total_cost_usd = 0.01
            } | ConvertTo-Json -Depth 5
        }
    }
    It 'first turn: safety flags, json output, no resume, stdin carries the flattened history' {
        InModuleScope PowerGenAI {
            $script:genAIChatHistory = @(
                @{ role = 'user'; content = 'earlier question' },
                @{ role = 'assistant'; content = 'earlier answer' }
            )
            Mock Invoke-GenAIClaudeCliProcess { @{ ExitCode = 0; StdOut = $script:okJson } }
            $r = Invoke-GenAIClaudeTurn -UserInput 'new question'
            $r | Should -Be 'Hello from Claude'
            Should -Invoke Invoke-GenAIClaudeCliProcess -Times 1 -Exactly -ParameterFilter {
                ($ArgumentList -contains '-p') -and
                ($ArgumentList -contains '--output-format') -and ($ArgumentList -contains 'json') -and
                ($ArgumentList -contains '--tools') -and
                ($ArgumentList -contains '--disallowedTools') -and ($ArgumentList -contains 'mcp__*') -and
                ($ArgumentList -contains '--safe-mode') -and
                (-not ($ArgumentList -contains '--resume')) -and
                ($ArgumentList -contains '--model') -and ($ArgumentList -contains 'sonnet') -and
                ($StdinText -match 'earlier question') -and ($StdinText -match 'new question')
            }
        }
    }
    It 'stores the session id and resumes on the next turn with bare input' {
        InModuleScope PowerGenAI {
            Mock Invoke-GenAIClaudeCliProcess { @{ ExitCode = 0; StdOut = $script:okJson } }
            [void](Invoke-GenAIClaudeTurn -UserInput 'first')
            $script:genAIClaudeSessionId | Should -Be 'sess-123'
            [void](Invoke-GenAIClaudeTurn -UserInput 'second')
            Should -Invoke Invoke-GenAIClaudeCliProcess -Times 1 -Exactly -ParameterFilter {
                ($ArgumentList -contains '--resume') -and ($ArgumentList -contains 'sess-123') -and
                ($StdinText -eq 'second')
            }
        }
    }
    It 'maps usage into the OpenAI shape' {
        InModuleScope PowerGenAI {
            Mock Invoke-GenAIClaudeCliProcess { @{ ExitCode = 0; StdOut = $script:okJson } }
            [void](Invoke-GenAIClaudeTurn -UserInput 'q')
            $script:genAILastUsage.prompt_tokens | Should -Be 100
            $script:genAILastUsage.completion_tokens | Should -Be 20
            $script:genAILastUsage.total_tokens | Should -Be 120
        }
    }
    It 'a failed resume resets the session and retries once with flattened history' {
        InModuleScope PowerGenAI {
            $script:genAIClaudeSessionId = 'stale-sess'
            $script:genAIChatHistory = @(@{ role = 'user'; content = 'old' }, @{ role = 'assistant'; content = 'reply' })
            $script:callN = 0
            Mock Invoke-GenAIClaudeCliProcess {
                $script:callN++
                if ($script:callN -eq 1) { @{ ExitCode = 1; StdOut = '' } }
                else { @{ ExitCode = 0; StdOut = $script:okJson } }
            }
            $r = Invoke-GenAIClaudeTurn -UserInput 'q'
            $r | Should -Be 'Hello from Claude'
            $script:callN | Should -Be 2
            $script:genAIClaudeSessionId | Should -Be 'sess-123'
        }
    }
    It 'throws on is_error with the result text' {
        InModuleScope PowerGenAI {
            $err = @{ type = 'result'; is_error = $true; result = 'overloaded'; session_id = 's' } | ConvertTo-Json
            Mock Invoke-GenAIClaudeCliProcess { @{ ExitCode = 0; StdOut = $err } }
            { Invoke-GenAIClaudeTurn -UserInput 'q' } | Should -Throw '*overloaded*'
        }
    }
    It 'does not pass --model for a non-claude model id' {
        InModuleScope PowerGenAI {
            $script:genAIActiveModel = 'gemini-3.1-pro-preview'
            Mock Invoke-GenAIClaudeCliProcess { @{ ExitCode = 0; StdOut = $script:okJson } }
            [void](Invoke-GenAIClaudeTurn -UserInput 'q')
            Should -Invoke Invoke-GenAIClaudeCliProcess -Times 1 -Exactly -ParameterFilter {
                -not ($ArgumentList -contains '--model')
            }
        }
    }
}
```

- [ ] **Step 2: Verify failure.**

- [ ] **Step 3a:** create `Private/Invoke-GenAIClaudeCliProcess.ps1`:

```powershell
function Invoke-GenAIClaudeCliProcess {
    <#
    .SYNOPSIS
        Runs the claude CLI with arguments and stdin text; returns @{ ExitCode; StdOut }.
    .DESCRIPTION
        The thin, mockable process boundary for the claude provider. Prompts travel via STDIN
        (quoting-safe; no Windows argument-length limits). Stderr is discarded into the exit
        code signal - callers branch on ExitCode and the JSON is_error field.
    .PARAMETER ArgumentList
        claude arguments (e.g. -p --output-format json ...).
    .PARAMETER StdinText
        The prompt text piped to stdin.
    .EXAMPLE
        Invoke-GenAIClaudeCliProcess -ArgumentList @('-p','--output-format','json') -StdinText 'hi'
    .NOTES
        PowerShell 7.6+. Private (not exported). CI-untested boundary (mocked in tests).
    #>
    [CmdletBinding()]
    param(
        [Parameter(Mandatory = $true)][string[]]$ArgumentList,
        [string]$StdinText = ''
    )
    $out = $StdinText | & claude @ArgumentList 2>$null
    return @{ ExitCode = $LASTEXITCODE; StdOut = ($out -join "`n") }
}
```

- [ ] **Step 3b:** create `Private/Invoke-GenAIClaudeTurn.ps1`:

```powershell
function Invoke-GenAIClaudeTurn {
    <#
    .SYNOPSIS
        Runs one chat turn against the Claude Code CLI (the 'claude' provider).
    .DESCRIPTION
        Session-threaded: the first turn sends the flattened prior history plus the new input
        and stores the returned session_id; later turns send only the new input with
        --resume <id> (cache-cheap). A failed resume (exit code != 0) resets the session and
        retries ONCE with full history. Safety flags ALWAYS present: --tools "" (no built-in
        tools), --disallowedTools mcp__* (no MCP), --safe-mode (no CLAUDE.md/hooks/skills
        leakage from the host machine). Pure text chat - the CLI cannot touch files or run
        commands. Usage maps into the OpenAI shape in $script:genAILastUsage.
    .PARAMETER UserInput
        The new user message.
    .EXAMPLE
        $reply = Invoke-GenAIClaudeTurn -UserInput 'hello'
    .NOTES
        PowerShell 7.6+. Private (not exported). Buffered (no token streaming in v1).
    #>
    [CmdletBinding()]
    param([Parameter(Mandatory = $true)][string]$UserInput)

    $baseArgs = @('-p', '--output-format', 'json', '--tools', '', '--disallowedTools', 'mcp__*', '--safe-mode')
    if ($script:genAIActiveModel -match '^(sonnet|opus|haiku|fable|claude-)') {
        $baseArgs += @('--model', [string]$script:genAIActiveModel)
    }

    $flattenHistory = {
        $parts = [System.Collections.Generic.List[string]]::new()
        foreach ($m in @($script:genAIChatHistory)) {
            $parts.Add(("[" + $m.role + "]`n" + $m.content))
        }
        $parts.Add("[user]`n" + $UserInput)
        ($parts -join "`n`n")
    }

    if ($script:genAIClaudeSessionId) {
        $r = Invoke-GenAIClaudeCliProcess -ArgumentList ($baseArgs + @('--resume', [string]$script:genAIClaudeSessionId)) -StdinText $UserInput
        if ($r.ExitCode -ne 0) {
            # Stale/lost session: start fresh with the full transcript so no context is lost.
            $script:genAIClaudeSessionId = $null
            $r = Invoke-GenAIClaudeCliProcess -ArgumentList $baseArgs -StdinText (& $flattenHistory)
        }
    } else {
        $r = Invoke-GenAIClaudeCliProcess -ArgumentList $baseArgs -StdinText (& $flattenHistory)
    }

    if ($r.ExitCode -ne 0) { throw "claude CLI failed (exit $($r.ExitCode))." }
    $parsed = $r.StdOut | ConvertFrom-Json
    if ($parsed.is_error) { throw "claude CLI error: $($parsed.result)" }

    if ($parsed.session_id) { $script:genAIClaudeSessionId = [string]$parsed.session_id }
    if ($parsed.usage) {
        $pt = [int]$parsed.usage.input_tokens
        $ct = [int]$parsed.usage.output_tokens
        $script:genAILastUsage = @{ prompt_tokens = $pt; completion_tokens = $ct; total_tokens = ($pt + $ct) }
    }
    return [string]$parsed.result
}
```

- [ ] **Step 4: Verify pass (6/6).**

- [ ] **Step 5: Commit**
```powershell
git add Private/Invoke-GenAIClaudeCliProcess.ps1 Private/Invoke-GenAIClaudeTurn.ps1 tests/Private.ClaudeTurn.Tests.ps1
git commit -m "feat: claude CLI provider - session-threaded turns behind a mockable process wrapper"
```

---

### Task 4: Chat-turn routing + header provider prefix

**Files:**
- Modify: `Private/Invoke-GenAIChatTurn.ps1`, `Private/Update-GenAITuiHeader.ps1`
- Test: append to `tests/Private.InvokeGenAIChatTurn.Tests.ps1` and `tests/Private.TuiHeader.Tests.ps1`

- [ ] **Step 1: Append failing tests.** To `tests/Private.InvokeGenAIChatTurn.Tests.ps1` (inside the Describe):

```powershell
    It 'routes to the claude CLI turn when the cli provider is active' {
        InModuleScope PowerGenAI {
            $script:genAIProvider = @{ Name = 'claude'; Kind = 'cli' }
            try {
                Mock Invoke-GenAIClaudeTurn { 'cli reply' }
                Mock Invoke-GenAIStreamCall { }
                Mock Invoke-GenAIRestCall { }
                $script:got = [System.Collections.Generic.List[string]]::new()
                $r = Invoke-GenAIChatTurn -UserInput 'hi' -MaxHistoryTokens 12000 -OnLine { param($Text, $Color) $script:got.Add($Text) }
                $r | Should -Be 'cli reply'
                $script:got -contains 'cli reply' | Should -BeTrue
                $script:genAIChatHistory.Count | Should -Be 2
                Should -Invoke Invoke-GenAIStreamCall -Times 0 -Exactly
                Should -Invoke Invoke-GenAIRestCall -Times 0 -Exactly
            } finally { $script:genAIProvider = $null }
        }
    }
    It 'cli provider failure emits a red line and does not poison history' {
        InModuleScope PowerGenAI {
            $script:genAIProvider = @{ Name = 'claude'; Kind = 'cli' }
            try {
                Mock Invoke-GenAIClaudeTurn { throw 'claude CLI error: overloaded' }
                $r = Invoke-GenAIChatTurn -UserInput 'hi' -MaxHistoryTokens 12000 -OnLine { param($Text, $Color) }
                $null -eq $r | Should -BeTrue
                $script:genAIChatHistory.Count | Should -Be 0
            } finally { $script:genAIProvider = $null }
        }
    }
```

To `tests/Private.TuiHeader.Tests.ps1` (inside the Describe):

```powershell
    It 'prefixes the model with the provider name when not stark' {
        InModuleScope PowerGenAI {
            $script:genAIActiveModel = 'llama3.2:3b'; $script:genAIStreamEnabled = $true
            $script:genAIJsonModeSupported = $null; $script:genAIChatHistory = @()
            $script:genAIProvider = @{ Name = 'ollama'; Kind = 'http' }
            try {
                $st = @{ Header = @{ Version = ''; Model = ''; Turns = 0; Tokens = 0; StreamOn = $false; JsonMode = '?'; LastTurnSeconds = $null } }
                Update-GenAITuiHeader -State $st
                $st.Header.Model | Should -Be 'ollama:llama3.2:3b'
            } finally { $script:genAIProvider = $null }
        }
    }
```

- [ ] **Step 2: Verify red.**

- [ ] **Step 3a: Invoke-GenAIChatTurn** — immediately after the `$script:genAILastUsage = $null` line, add:

```powershell
    # CLI-kind providers (claude) bypass the HTTP stream/buffer paths entirely.
    if ($script:genAIProvider -and $script:genAIProvider.Kind -eq 'cli') {
        try {
            $aiText = Invoke-GenAIClaudeTurn -UserInput $UserInput
        } catch {
            & $OnLine ("Provider error: " + $_.Exception.Message) 'Red'
            return $null
        }
        $state = @{ Buf = ''; InCode = $false }
        $r = ConvertTo-GenAIStreamLine -State $state -Text ($aiText + "`n")
        foreach ($l in $r.Lines) { & $OnLine $l.Text $l.Color }
        $script:genAIChatHistory = $outbound + @{ role = "assistant"; content = $aiText }
        return $aiText
    }
```

(NOTE: this sits after `$outbound`/`$sendMessages`/`$body` are built — `$outbound` is reused for the history commit; `$sendMessages`/`$body` are simply unused on this path.)

- [ ] **Step 3b: Update-GenAITuiHeader** — replace:
```powershell
    $State.Header.Model = [string]$script:genAIActiveModel
```
with:
```powershell
    $providerPrefix = ''
    if ($script:genAIProvider -and $script:genAIProvider.Name -ne 'stark') {
        $providerPrefix = [string]$script:genAIProvider.Name + ':'
    }
    $State.Header.Model = $providerPrefix + [string]$script:genAIActiveModel
```

- [ ] **Step 4: Verify** — both appended test files green (ChatTurn 7, TuiHeader 4); full suite green.

- [ ] **Step 5: Commit**
```powershell
git add Private/Invoke-GenAIChatTurn.ps1 Private/Update-GenAITuiHeader.ps1 tests/Private.InvokeGenAIChatTurn.Tests.ps1 tests/Private.TuiHeader.Tests.ps1
git commit -m "feat: cli-provider routing in the chat turn + provider-tagged header"
```

---

### Task 5: `/provider` command, per-provider `/models`, buildfeature guard, startup init

**Files:**
- Create: `Public/Set-GenAIProvider.ps1`
- Modify: `Public/Get-GenAIModels.ps1`, `Public/New-GenAIFeature.ps1` (guard only), `Public/Start-GenAIChat.ps1` (init + /clear reset)
- Test: `tests/Public.SetGenAIProvider.Tests.ps1` (new)

- [ ] **Step 1: Failing tests** — create `tests/Public.SetGenAIProvider.Tests.ps1`:

```powershell
BeforeAll {
    Import-Module (Join-Path $PSScriptRoot '_helpers\TestHelpers.psm1') -Force -Global
    Import-PowerGenAIForTest
}

Describe 'Set-GenAIProvider (/provider)' {
    BeforeEach {
        InModuleScope PowerGenAI {
            $script:genAIProvider = $null
            $script:genAIClaudeSessionId = 'leftover'
            $script:genAIJsonModeSupported = $true
        }
    }
    AfterEach { InModuleScope PowerGenAI { $script:genAIProvider = $null } }
    It 'is registered as /provider' {
        InModuleScope PowerGenAI {
            $script:GenAISlashCommands.ContainsKey('provider') | Should -BeTrue
        }
    }
    It 'lists providers with the active one marked when called bare' {
        InModuleScope PowerGenAI {
            Mock Write-Host { }
            Set-GenAIProvider -CommandInput ''
            Should -Invoke Write-Host -ParameterFilter { $Object -match 'stark' }
        }
    }
    It 'switches provider and resets per-provider session state' {
        InModuleScope PowerGenAI {
            Mock Write-Host { }
            Set-GenAIProvider -CommandInput 'ollama'
            $script:genAIProvider.Name | Should -Be 'ollama'
            $script:genAIClaudeSessionId | Should -BeNullOrEmpty
            $null -eq $script:genAIJsonModeSupported | Should -BeTrue
        }
    }
    It 'reports an actionable error for unconfigured providers without switching' {
        InModuleScope PowerGenAI {
            $script:savedW = @{ U = $env:POWERGENAI_OPENWEBUI_URL; K = $env:POWERGENAI_OPENWEBUI_KEY }
            $env:POWERGENAI_OPENWEBUI_URL = $null; $env:POWERGENAI_OPENWEBUI_KEY = $null
            try {
                Mock Write-Host { }
                Set-GenAIProvider -CommandInput 'openwebui'
                $null -eq $script:genAIProvider | Should -BeTrue
                Should -Invoke Write-Host -ParameterFilter { $Object -match 'POWERGENAI_OPENWEBUI_URL' }
            } finally {
                $env:POWERGENAI_OPENWEBUI_URL = $script:savedW.U
                $env:POWERGENAI_OPENWEBUI_KEY = $script:savedW.K
            }
        }
    }
}

Describe 'buildfeature guards the cli provider' {
    It 'aborts with a notice and makes no calls when claude is active' {
        InModuleScope PowerGenAI {
            $script:genAIProvider = @{ Name = 'claude'; Kind = 'cli' }
            try {
                Mock Write-Host { }
                Mock Invoke-GenAIRestCall { }
                Mock Invoke-GenAIClaudeCliProcess { }
                Mock Read-GenAIPrompt { 'should-not-be-asked' }
                New-GenAIFeature -Description 'anything'
                Should -Invoke Invoke-GenAIRestCall -Times 0 -Exactly
                Should -Invoke Invoke-GenAIClaudeCliProcess -Times 0 -Exactly
                Should -Invoke Read-GenAIPrompt -Times 0 -Exactly
                Should -Invoke Write-Host -ParameterFilter { $Object -match 'http provider' }
            } finally { $script:genAIProvider = $null }
        }
    }
}
```

- [ ] **Step 2: Verify red.**

- [ ] **Step 3a:** create `Public/Set-GenAIProvider.ps1`:

```powershell
function Set-GenAIProvider {
    <#
    .SYNOPSIS
        Shows or switches the active AI backend (the /provider command).
    .DESCRIPTION
        Bare: lists the registry with the active provider marked and each entry's readiness.
        With a name: resolves it (validating required env/CLI), switches, and resets
        per-provider session state (the JSON-mode probe cache and the claude CLI session).
        The default provider is stark - the DoD gateway; ollama/openwebui/claude exist for
        development and testing away from IL5.
    .PARAMETER CommandInput
        Provider name to switch to; empty lists.
    .EXAMPLE
        /provider ollama
    .NOTES
        PowerShell 7.6+. Registered as /provider.
    #>
    [CmdletBinding()]
    param([string]$CommandInput)

    $name = ([string]$CommandInput).Trim()
    if ([string]::IsNullOrWhiteSpace($name)) {
        $active = if ($script:genAIProvider) { $script:genAIProvider.Name } else { 'stark' }
        Write-Host "`nProviders (active: $active):" -ForegroundColor Yellow
        $reg = Get-GenAIProviderRegistry
        foreach ($key in ($reg.Keys | Sort-Object)) {
            $mark = if ($key -eq $active) { '*' } else { ' ' }
            Write-Host (" $mark /provider " + $key.PadRight(10) + ' ' + $reg[$key].Description) -ForegroundColor Gray
        }
        Write-Host ""
        return
    }

    try {
        $p = Resolve-GenAIProvider -Name $name
    } catch {
        Write-Host "`n• $($_.Exception.Message)`n" -ForegroundColor Red
        return
    }
    $script:genAIProvider = $p
    $script:genAIClaudeSessionId = $null
    $script:genAIJsonModeSupported = $null
    Write-Host "`n• Provider: $($p.Name). Check /models and /model for a matching model id.`n" -ForegroundColor Green
}

Register-GenAISlashCommand -Name "provider" -Description "Show or switch the AI backend (stark/ollama/openwebui/claude)" -Type "Action" -Action {
    param($CommandInput)
    Set-GenAIProvider -CommandInput $CommandInput
}
```

(Match the EXISTING Register-GenAISlashCommand call style used by other Public files — read one first; if the registrar takes a scriptblock without param, adapt to the file's actual idiom and report.)

- [ ] **Step 3b: Get-GenAIModels** — read the file; it calls `Invoke-GenAIRestCall -Endpoint 'models'`. Add a cli-provider branch at the top of the function body:

```powershell
    if ($script:genAIProvider -and $script:genAIProvider.Kind -eq 'cli') {
        Write-Host "`nClaude CLI provider: use /model with sonnet, opus, haiku, fable, or a full claude-* id (passed through to the CLI).`n" -ForegroundColor Yellow
        return
    }
```
(The HTTP path needs NO change — Invoke-GenAIRestCall already resolves the per-provider models path.)

- [ ] **Step 3c: New-GenAIFeature** — at the very top of the function body (before any prompt/audit work), add:

```powershell
    if ($script:genAIProvider -and $script:genAIProvider.Kind -eq 'cli') {
        Write-Host "`n• /buildfeature requires an http provider (its JSON-envelope flow targets the gateway contract). Switch with /provider stark (or ollama/openwebui) and retry.`n" -ForegroundColor Yellow
        return
    }
```

- [ ] **Step 3d: Start-GenAIChat** — in the function body, right BEFORE the `$useTui = -not $Classic` line, add:

```powershell
    # Active backend: POWERGENAI_PROVIDER selects at startup (default stark); bad config
    # falls back to stark with a notice rather than blocking the session.
    if (-not [string]::IsNullOrWhiteSpace($env:POWERGENAI_PROVIDER)) {
        try { $script:genAIProvider = Resolve-GenAIProvider -Name $env:POWERGENAI_PROVIDER }
        catch {
            Write-Host "• Provider '$($env:POWERGENAI_PROVIDER)' unavailable ($($_.Exception.Message)) - using stark." -ForegroundColor Yellow
            $script:genAIProvider = $null
        }
    }
```

Then locate the registered `/clear` handler (it lives in PowerGenAI.psm1 — search `clear` registration there) — wherever chat history is reset, also add `$script:genAIClaudeSessionId = $null`. If /clear is registered in the psm1, edit THERE and include the file in the commit; report the location you found.

- [ ] **Step 4: Verify** — new file 5/5; `./build.ps1 -Task Test` full green (expect 331 = 323 + 3 (T4) + 5 (T5); report exact).

- [ ] **Step 5: Commit**
```powershell
git add -A
git commit -m "feat: /provider command, per-provider /models, buildfeature http guard, startup init"
```

---

### Task 6: Docs + full CI

**Files:**
- Modify: `CLAUDE.md`

- [ ] **Step 1: CLAUDE.md** — golden rule 2 currently reads:
```
2. **One gateway path.** Every AI call goes through `Invoke-GenAIRestCall` (Private). Pass a **raw
   hashtable** to `-Body` — it serializes; never `ConvertTo-Json` yourself. Never call an external
   AI endpoint (no `googleapis.com`, no `api.openai.com`).
```
Replace with:
```
2. **One provider layer.** Every AI call goes through the provider-resolved choke points:
   `Invoke-GenAIRestCall`/`Invoke-GenAIStreamCall` (http) or `Invoke-GenAIClaudeTurn` (the claude
   CLI). Pass a **raw hashtable** to `-Body` — it serializes; never `ConvertTo-Json` yourself.
   No endpoint constants outside `Get-GenAIProviderRegistry`; the DEFAULT provider is the STARK
   gateway and the IL5 deployment never needs another. `/provider` switches (ollama, openwebui,
   claude) for development and testing away from IL5.
```
Also append one Architecture bullet after the TUI bullet:
```
- Providers: `Get-GenAIProviderRegistry`/`Resolve-GenAIProvider`/`Get-GenAIProviderRequest`
  (stark default; ollama `http://localhost:11434` `/v1/*`; openwebui `POWERGENAI_OPENWEBUI_URL`
  `/api/*` + key; claude = `claude -p` shell-out via `Invoke-GenAIClaudeTurn` — session-threaded
  `--resume`, stdin prompts, pure-chat safety flags `--tools ""`/`--disallowedTools mcp__*`/
  `--safe-mode`, buffered). `/provider` switches; `POWERGENAI_PROVIDER` sets startup; header
  shows `provider:model` when not stark; /buildfeature requires an http provider.
```

- [ ] **Step 2:** `./build.ps1 -Task CI` — lint at the 5-finding/0-error baseline (suppress NEW warnings only via the established attribute pattern with truthful justifications; `Set-GenAIProvider` will trip PSUseShouldProcess — suppress with justification "switches an in-memory session backend; no system state"); ALL tests pass (report exact, ~331).

- [ ] **Step 3: Commit**
```powershell
git add -A
git commit -m "docs: provider layer - golden rule 2 rewrite + architecture notes"
```

---

## Plan self-review (done at write time)

- **Spec coverage:** §1 -> T1; §2 -> T2 (byte-identity pinned by tests using the EXACT pre-change URL/header/throw-message); §3 -> T3 (+T4 routing); §4 -> T5 (+T4 header). ACs: 1 -> T6; 2 -> T2 stark tests + full-suite green; 3 -> T1/T2 tests; 4 -> T3 tests; 5 -> T5 tests; 6 -> T6.
- **Placeholders:** none; two intentional adapt-and-report points (registrar idiom in T5-3a, /clear location in T5-3d) because those files' exact current text is not reproduced here — both instruct the implementer to read first and report.
- **Type consistency:** provider shape (Name/Kind/BaseUrl/ChatPath/ModelsPath/ApiKey) consistent across T1 registry, T1 request helper, T2 call sites, T4 routing/header, T5 command; process wrapper contract @{ExitCode;StdOut} between T3a and T3b; usage mapping matches Format-GenAITokenUsage's expected keys (prompt_tokens/completion_tokens/total_tokens).
- **Suite arithmetic:** 310 + 9 (T1) + 4 (T2) + 6 (T3) + 3 (T4) + 5 (T5) = 337. T5 Step 4's "expect 331" is WRONG — use 337; verify against the actual run and report exact.
```
