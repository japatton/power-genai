BeforeAll {
    Import-Module (Join-Path $PSScriptRoot '_helpers\TestHelpers.psm1') -Force -Global
    Import-PowerGenAIForTest
}
Describe 'Invoke-GenAIChatTurn passes Segments to OnLine' {
    It 'delivers inline-code and table segments through the OnLine callback (buffered path)' {
        InModuleScope PowerGenAI {
            $script:genAIChatHistory = @()
            $script:genAIActiveModel = 'test-model'
            $script:genAIStreamEnabled = $false      # force buffered path
            $script:genAIProvider = $null
            $script:genAIPendingAttachment = $null
            Mock Test-GenAIColorSupported { $true }
            $content = 'use `Get-Date` now' + "`n" + '| A | B |' + "`n" + '| --- | --- |' + "`n" + '| 1 | 2 |'
            Mock Invoke-GenAIRestCall { New-GatewayResponse -Content $content }

            $captured = [System.Collections.Generic.List[hashtable]]::new()
            $null = Invoke-GenAIChatTurn -UserInput 'hi' -MaxHistoryTokens 12000 -OnLine {
                param($Text, $Color, $Segments)
                $captured.Add(@{ Text = $Text; Color = $Color; Segments = $Segments })
            }

            # An inline-code line arrived with a 'code'-role 'Get-Date' segment.
            $codeLine = $captured | Where-Object { $_.Segments -and (@($_.Segments) | Where-Object { $_.Color -eq 'code' -and $_.Text -eq 'Get-Date' }) }
            @($codeLine).Count | Should -BeGreaterThan 0
            # Bordered table lines arrived WITH segments (not raw pipe text).
            $borderLine = $captured | Where-Object { $_.Text -match '┌|│|└' -and $_.Segments }
            @($borderLine).Count | Should -BeGreaterThan 0
        }
    }
}
