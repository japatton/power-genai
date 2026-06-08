BeforeAll {
    Import-Module (Join-Path $PSScriptRoot '_helpers\TestHelpers.psm1') -Force -Global
    Import-PowerGenAIForTest
}

Describe 'Get-GenAILogSummary (/summarize-log)' {
    BeforeEach {
        $script:tmpLog = Join-Path ([System.IO.Path]::GetTempPath()) ('pgailog_' + [guid]::NewGuid().ToString('N') + '.log')
    }
    AfterEach {
        if (Test-Path -LiteralPath $script:tmpLog) { Remove-Item -LiteralPath $script:tmpLog -Force }
    }

    It 'summarizes the tail of a log file' {
        InModuleScope PowerGenAI -Parameters @{ P = $script:tmpLog } {
            param($P)
            Set-Content -LiteralPath $P -Value @('line one', 'ERROR something MARKER_XYZ', 'line three') -Encoding UTF8
            $p = Get-GenAILogSummary -CommandInput $P
            $p | Should -Match 'MARKER_XYZ'
            $p | Should -Match 'Summarize'
        }
    }
    It 'redacts secrets in the log' {
        InModuleScope PowerGenAI -Parameters @{ P = $script:tmpLog } {
            param($P)
            Set-Content -LiteralPath $P -Value 'connecting with password=hunter2' -Encoding UTF8
            $p = Get-GenAILogSummary -CommandInput $P
            $p | Should -Match '\[REDACTED\]'
            $p | Should -Not -Match 'hunter2'
        }
    }
    It 'returns usage on empty input' {
        InModuleScope PowerGenAI { Get-GenAILogSummary -CommandInput '' | Should -Match '/summarize-log' }
    }
    It 'reports a missing file' {
        InModuleScope PowerGenAI { Get-GenAILogSummary -CommandInput 'Z:\nope\missing.log' | Should -Match 'no such file' }
    }
}
