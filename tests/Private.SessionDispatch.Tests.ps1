BeforeAll {
    Import-Module (Join-Path $PSScriptRoot '_helpers\TestHelpers.psm1') -Force -Global
    Import-PowerGenAIForTest
}
Describe 'classic ! dispatch uses the session working dir' {
    It 'passes -WorkingDirectory to Invoke-GenAINativeCommand' {
        InModuleScope PowerGenAI {
            $script:sessRoot = Join-Path $TestDrive ([Guid]::NewGuid().ToString('N'))
            Mock Get-GenAISessionPath { $script:sessRoot }
            $script:q = [System.Collections.Queue]::new(); $script:q.Enqueue('!Get-Location'); $script:q.Enqueue('/exit')
            Mock Read-GenAILine { if ($script:q.Count -eq 0) { throw 'x' } $script:q.Dequeue() }
            Mock Show-GenAIBanner { }; Mock Write-Host { }; Mock Clear-Host { }
            Mock Import-GenAIProjectContext { @{ Context = $null; Loaded = @(); Truncated = $false } }
            Mock Get-GenAISessionList { @() }                       # force default-session creation
            Mock Save-GenAISession { }
            Mock Get-GenAITuiMode { 'Classic' }                      # go classic
            $script:capturedWd = $null
            Mock Invoke-GenAINativeCommand { $script:capturedWd = $WorkingDirectory }
            Start-GenAIChat -PersistHistory:$false | Out-Null
            $script:capturedWd | Should -Not -BeNullOrEmpty
        }
    }
}
