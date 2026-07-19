BeforeAll {
    Import-Module (Join-Path $PSScriptRoot '_helpers\TestHelpers.psm1') -Force -Global
    Import-PowerGenAIForTest
    # Get-CimInstance is Windows-only; stub it on other platforms so Pester can attach mocks
    # (these tests exercise the platform-neutral prompt building, not CIM itself).
    $script:__cimStubbed = $false
    if (-not (Get-Command Get-CimInstance -ErrorAction SilentlyContinue)) {
        function global:Get-CimInstance { [CmdletBinding()] param([string]$ClassName) }
        $script:__cimStubbed = $true
    }
}
AfterAll {
    if ($script:__cimStubbed) { Remove-Item Function:\Get-CimInstance -ErrorAction SilentlyContinue }
}

Describe 'Triage commands' {
    It 'registers the four triage commands as Prompt type' {
        InModuleScope PowerGenAI {
            foreach ($c in 'triage-processes', 'triage-services', 'triage-connections', 'triage-persistence') {
                $script:GenAISlashCommands.ContainsKey($c) | Should -BeTrue
                $script:GenAISlashCommands[$c].Type | Should -Be 'Prompt'
            }
        }
    }

    It 'process triage builds a prompt from collected data, with secrets redacted' {
        InModuleScope PowerGenAI {
            Mock Write-Host { }
            Mock Get-CimInstance {
                @([pscustomobject]@{
                        ProcessId       = 4242
                        Name            = 'evil.exe'
                        ExecutablePath  = 'C:\Temp\evil.exe'
                        ParentProcessId = 1
                        CommandLine     = 'evil.exe --password=hunter2'
                    })
            } -ParameterFilter { $ClassName -eq 'Win32_Process' }
            Mock Test-Path { $false }   # skip the signature lookup branch

            $p = Get-GenAIProcessTriage
            $p | Should -Match 'evil\.exe'
            $p | Should -Match 'Running processes'
            $p | Should -Match '\[REDACTED\]'
            $p | Should -Not -Match 'hunter2'
        }
    }

    It 'appends the focus hint from CommandInput to the prompt' {
        InModuleScope PowerGenAI {
            Mock Write-Host { }
            Mock Get-CimInstance {
                @([pscustomobject]@{ ProcessId = 1; Name = 'x.exe'; ExecutablePath = 'C:\x.exe'; ParentProcessId = 0; CommandLine = 'x' })
            } -ParameterFilter { $ClassName -eq 'Win32_Process' }
            Mock Test-Path { $false }
            $p = Get-GenAIProcessTriage -CommandInput 'crypto miners'
            $p | Should -Match 'Focus especially on: crypto miners'
        }
    }
}
