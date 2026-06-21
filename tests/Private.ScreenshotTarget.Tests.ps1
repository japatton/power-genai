BeforeAll {
    Import-Module (Join-Path $PSScriptRoot '_helpers\TestHelpers.psm1') -Force -Global
    Import-PowerGenAIForTest
}

Describe 'Get-GenAIScreenshotTarget' {
    It "routes 'clip' to Clip mode with no path" {
        InModuleScope PowerGenAI {
            $r = Get-GenAIScreenshotTarget -Arg 'clip' -SessionDir 'C:\sess' -Timestamp '20260621-120000'
            $r.Mode | Should -Be 'Clip'
            $r.Path | Should -BeNullOrEmpty
        }
    }
    It "matches 'clip' case-insensitively" {
        InModuleScope PowerGenAI {
            (Get-GenAIScreenshotTarget -Arg 'CLIP' -SessionDir 'C:\sess' -Timestamp '20260621-120000').Mode | Should -Be 'Clip'
        }
    }
    It 'empty arg with a session dir builds shot-<ts>.png under the session dir' {
        InModuleScope PowerGenAI {
            $r = Get-GenAIScreenshotTarget -Arg '' -SessionDir 'C:\sess' -Timestamp '20260621-120000'
            $r.Mode | Should -Be 'File'
            $r.Path | Should -Be (Join-Path 'C:\sess' 'shot-20260621-120000.png')
        }
    }
    It 'empty arg with no session dir falls back to %APPDATA%\PowerGenAI\screenshots' {
        InModuleScope PowerGenAI {
            $r = Get-GenAIScreenshotTarget -Arg '' -SessionDir '' -Timestamp '20260621-120000'
            $expected = Join-Path (Join-Path $env:APPDATA 'PowerGenAI\screenshots') 'shot-20260621-120000.png'
            $r.Mode | Should -Be 'File'
            $r.Path | Should -Be $expected
        }
    }
    It 'relative path with a session dir joins under the session dir' {
        InModuleScope PowerGenAI {
            $r = Get-GenAIScreenshotTarget -Arg 'pics\a.png' -SessionDir 'C:\sess' -Timestamp '20260621-120000'
            $r.Mode | Should -Be 'File'
            $r.Path | Should -Be (Join-Path 'C:\sess' 'pics\a.png')
        }
    }
    It 'rooted path is used as-is even with a session dir' {
        InModuleScope PowerGenAI {
            (Get-GenAIScreenshotTarget -Arg 'C:\out\a.png' -SessionDir 'C:\sess' -Timestamp '20260621-120000').Path | Should -Be 'C:\out\a.png'
        }
    }
    It 'relative path with no session dir is used as-is' {
        InModuleScope PowerGenAI {
            (Get-GenAIScreenshotTarget -Arg 'a.png' -SessionDir '' -Timestamp '20260621-120000').Path | Should -Be 'a.png'
        }
    }
}
