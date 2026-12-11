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

Describe 'Get-GenAIDefaultProvider' {
    BeforeEach {
        $script:savedDefaultEnv = @{
            P = $env:POWERGENAI_PROVIDER; OURL = $env:POWERGENAI_OLLAMA_URL
            WURL = $env:POWERGENAI_OPENWEBUI_URL; WKEY = $env:POWERGENAI_OPENWEBUI_KEY
        }
        $env:POWERGENAI_PROVIDER = $null; $env:POWERGENAI_OLLAMA_URL = $null
        $env:POWERGENAI_OPENWEBUI_URL = $null; $env:POWERGENAI_OPENWEBUI_KEY = $null
    }
    AfterEach {
        $env:POWERGENAI_PROVIDER = $script:savedDefaultEnv.P
        $env:POWERGENAI_OLLAMA_URL = $script:savedDefaultEnv.OURL
        $env:POWERGENAI_OPENWEBUI_URL = $script:savedDefaultEnv.WURL
        $env:POWERGENAI_OPENWEBUI_KEY = $script:savedDefaultEnv.WKEY
    }
    It 'is the gateway, as no provider at all, when the variable is unset' {
        InModuleScope PowerGenAI {
            $d = Get-GenAIDefaultProvider
            $d.Provider | Should -BeNullOrEmpty
            $d.Name | Should -Be 'stark'
            $d.Error | Should -Be ''
        }
    }
    It 'treats a blank value as unset' {
        InModuleScope PowerGenAI {
            $env:POWERGENAI_PROVIDER = '   '
            $d = Get-GenAIDefaultProvider
            $d.Provider | Should -BeNullOrEmpty
            $d.Name | Should -Be 'stark'
            $d.Error | Should -Be ''
        }
    }
    It 'materializes the named provider, with its own overrides applied' {
        InModuleScope PowerGenAI {
            $env:POWERGENAI_PROVIDER = 'OLLAMA'
            $env:POWERGENAI_OLLAMA_URL = 'http://box:11434/'
            $d = Get-GenAIDefaultProvider
            $d.Provider.Name | Should -Be 'ollama'
            $d.Provider.BaseUrl | Should -Be 'http://box:11434'
            $d.Name | Should -Be 'ollama'
            $d.Error | Should -Be ''
        }
    }
    It 'falls back to the gateway and says why for an unknown name' {
        InModuleScope PowerGenAI {
            $env:POWERGENAI_PROVIDER = 'nope'
            $d = Get-GenAIDefaultProvider
            $d.Provider | Should -BeNullOrEmpty
            $d.Name | Should -Be 'stark'
            $d.Error | Should -Match "Unknown provider 'nope'"
        }
    }
    It 'falls back to the gateway and says why when the provider lacks its own configuration' {
        InModuleScope PowerGenAI {
            $env:POWERGENAI_PROVIDER = 'openwebui'
            $d = Get-GenAIDefaultProvider
            $d.Provider | Should -BeNullOrEmpty
            $d.Name | Should -Be 'stark'
            $d.Error | Should -Match 'POWERGENAI_OPENWEBUI_URL'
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
