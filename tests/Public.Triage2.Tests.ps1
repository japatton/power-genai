BeforeAll {
    Import-Module (Join-Path $PSScriptRoot '_helpers\TestHelpers.psm1') -Force -Global
    Import-PowerGenAIForTest
    # Get-CimInstance / Get-HotFix are Windows-only; stub them on other platforms so Pester can
    # attach mocks (these tests exercise the platform-neutral prompt building, not CIM itself).
    $script:__winStubs = @()
    if (-not (Get-Command Get-CimInstance -ErrorAction SilentlyContinue)) {
        function global:Get-CimInstance { [CmdletBinding()] param([string]$ClassName) }
        $script:__winStubs += 'Get-CimInstance'
    }
    if (-not (Get-Command Get-HotFix -ErrorAction SilentlyContinue)) {
        function global:Get-HotFix { [CmdletBinding()] param() }
        $script:__winStubs += 'Get-HotFix'
    }
}
AfterAll {
    foreach ($cmd in $script:__winStubs) { Remove-Item ("Function:\" + $cmd) -ErrorAction SilentlyContinue }
}

Describe 'Round-2 triage / utility commands' {
    It 'registers the new commands as Prompt type' {
        InModuleScope PowerGenAI {
            foreach ($c in 'triage-tasks', 'triage-events', 'sysinfo', 'explain-error', 'summarize-log') {
                $script:GenAISlashCommands.ContainsKey($c) | Should -BeTrue
                $script:GenAISlashCommands[$c].Type | Should -Be 'Prompt'
            }
        }
    }

    It 'sysinfo builds a prompt from mocked OS info and hotfixes' {
        InModuleScope PowerGenAI {
            Mock Write-Host { }
            Mock Get-CimInstance {
                [pscustomobject]@{
                    Caption            = 'Windows X'
                    Version            = '10.0'
                    BuildNumber        = '12345'
                    InstallDate        = (Get-Date)
                    LastBootUpTime     = (Get-Date).AddDays(-3)
                    FreePhysicalMemory = 1048576
                }
            } -ParameterFilter { $ClassName -eq 'Win32_OperatingSystem' }
            Mock Get-HotFix { @([pscustomobject]@{ HotFixID = 'KB5000001'; Description = 'Update'; InstalledOn = (Get-Date) }) }

            $p = Get-GenAISystemInfo
            $p | Should -Match 'Windows X'
            $p | Should -Match 'KB5000001'
            $p | Should -Match 'patch'
        }
    }
}
