BeforeAll {
    Import-Module (Join-Path $PSScriptRoot '_helpers\TestHelpers.psm1') -Force -Global
    Import-PowerGenAIForTest
}

Describe 'ConvertTo-GenAIStreamLine' {
    It 'buffers partial text and emits completed lines with colors' {
        InModuleScope PowerGenAI {
            $r1 = ConvertTo-GenAIStreamLine -State $null -Text "hel"
            $r1.Lines.Count | Should -Be 0
            $r1.State.Buf | Should -Be 'hel'
            $r2 = ConvertTo-GenAIStreamLine -State $r1.State -Text "lo`nwor"
            $r2.Lines.Count | Should -Be 1
            $r2.Lines[0].Text | Should -Be 'hello'
            $r2.State.Buf | Should -Be 'wor'
        }
    }
    It 'strips trailing CR from CRLF lines' {
        InModuleScope PowerGenAI {
            $r = ConvertTo-GenAIStreamLine -State $null -Text "abc`r`n"
            $r.Lines[0].Text | Should -Be 'abc'
        }
    }
    It 'tracks code-block color state across lines' {
        InModuleScope PowerGenAI {
            $f = [string]([char]96) * 3
            $r = ConvertTo-GenAIStreamLine -State $null -Text ("$f`ncode line`n$f`nplain`n")
            $r.Lines.Count | Should -Be 4
            $r.Lines[1].Color | Should -Be 'Cyan'
            $r.Lines[3].Color | Should -Not -Be 'Cyan'
            $r.State.InCode | Should -BeFalse
        }
    }
    It 'flushes the trailing partial line on -Flush' {
        InModuleScope PowerGenAI {
            $r1 = ConvertTo-GenAIStreamLine -State $null -Text 'tail without newline'
            $r2 = ConvertTo-GenAIStreamLine -State $r1.State -Flush
            $r2.Lines.Count | Should -Be 1
            $r2.Lines[0].Text | Should -Be 'tail without newline'
            $r2.State.Buf | Should -Be ''
        }
    }
    It 'flush with empty buffer emits nothing' {
        InModuleScope PowerGenAI {
            (ConvertTo-GenAIStreamLine -State $null -Flush).Lines.Count | Should -Be 0
        }
    }
    It 'emits multiple lines from one chunk' {
        InModuleScope PowerGenAI {
            (ConvertTo-GenAIStreamLine -State $null -Text "a`nb`nc`n").Lines.Count | Should -Be 3
        }
    }
}
