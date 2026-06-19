# tests/Public.NativeCommandCwd.Tests.ps1
BeforeAll {
    Import-Module (Join-Path $PSScriptRoot '_helpers\TestHelpers.psm1') -Force -Global
    Import-PowerGenAIForTest
}
Describe 'Invoke-GenAINativeCommand -WorkingDirectory' {
    It 'runs in the given directory and restores the original cwd' {
        InModuleScope PowerGenAI {
            $target = (Get-Item $TestDrive).FullName
            $before = (Get-Location).Path
            $out = Invoke-GenAINativeCommand -CommandLine '(Get-Location).Path' -WorkingDirectory $target
            ([string]$out).TrimEnd('\') | Should -Be ($target.TrimEnd('\'))
            (Get-Location).Path | Should -Be $before
        }
    }
    It 'restores cwd even when the command throws' {
        InModuleScope PowerGenAI {
            Mock Write-Host { }
            $before = (Get-Location).Path
            Invoke-GenAINativeCommand -CommandLine 'throw "boom"' -WorkingDirectory (Get-Item $TestDrive).FullName
            (Get-Location).Path | Should -Be $before
        }
    }
}
Describe '/run honors the active session working directory' {
    It 'runs the /run action in $script:genAISessionWorkingDir and restores cwd' {
        InModuleScope PowerGenAI {
            $target = (Get-Item $TestDrive).FullName
            $before = (Get-Location).Path
            $script:genAISessionWorkingDir = $target
            try {
                $out = & $script:GenAISlashCommands['run'].Action '(Get-Location).Path'
            } finally {
                $script:genAISessionWorkingDir = $null
            }
            ([string]$out).TrimEnd('\') | Should -Be ($target.TrimEnd('\'))
            (Get-Location).Path | Should -Be $before
        }
    }
}
