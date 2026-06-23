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
            $r.Lines[1].Color | Should -Be 'code'
            $r.Lines[3].Color | Should -Not -Be 'code'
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

Describe 'ConvertTo-GenAIStreamLine segments & tables' {
    BeforeEach {
        # Force Unicode borders deterministically regardless of the test host's VT support.
        Mock Test-GenAIColorSupported { $true } -ModuleName PowerGenAI
    }
    It 'attaches inline segments to a paragraph line' {
        InModuleScope PowerGenAI {
            $r = ConvertTo-GenAIStreamLine -State $null -Text ('see `Get-Date` ok' + "`n")
            $r.Lines[0].Segments | Should -Not -BeNullOrEmpty
            ($r.Lines[0].Segments | Where-Object Color -eq 'code').Text | Should -Be 'Get-Date'
        }
    }
    It 'buffers a table block and emits bordered lines when it closes' {
        InModuleScope PowerGenAI {
            $txt = "| A | B |`n| --- | --- |`n| 1 | 2 |`n`n"   # blank line closes the table
            $r = ConvertTo-GenAIStreamLine -State $null -Text $txt
            $tableLines = @($r.Lines | Where-Object { $_.Text -match '┌|│|└' })
            $tableLines.Count | Should -BeGreaterThan 0
            ($r.Lines | ForEach-Object Text) -join "`n" | Should -Match 'A'
        }
    }
    It 'emits a buffered table on Flush at end of stream' {
        InModuleScope PowerGenAI {
            $r1 = ConvertTo-GenAIStreamLine -State $null -Text "| A | B |`n| --- | --- |`n| 1 | 2 |`n"
            $r2 = ConvertTo-GenAIStreamLine -State $r1.State -Flush
            ($r2.Lines | ForEach-Object Text) -join '' | Should -Match '└'  # bottom border emitted on flush
        }
    }
    It 'renders a lone pipe row (no delimiter) as a normal line, not a table' {
        InModuleScope PowerGenAI {
            # A lone pipe row with no delimiter following it must flush as a normal line
            # when the next non-table line arrives (not buffered as a table block).
            $r = ConvertTo-GenAIStreamLine -State $null -Text "a | b is not a table`nnext line`n"
            ($r.Lines | ForEach-Object Text) -join '' | Should -Not -Match '┌'
            ($r.Lines | ForEach-Object Text) -join '' | Should -Match 'not a table'
        }
    }
    It 'does not treat ordinary text as a table' {
        InModuleScope PowerGenAI {
            $r = ConvertTo-GenAIStreamLine -State $null -Text "just text`n"
            ($r.Lines | ForEach-Object Text) -join '' | Should -Not -Match '┌'
        }
    }
    It 'splits two adjacent tables (no blank line between) into two bordered blocks' {
        InModuleScope PowerGenAI {
            $txt = "| A | B |`n| --- | --- |`n| 1 | 2 |`n| C | D |`n| --- | --- |`n| 3 | 4 |`n`n"
            $r = ConvertTo-GenAIStreamLine -State $null -Text $txt
            $tops = @($r.Lines | Where-Object { $_.Text -match '^┌' })
            $tops.Count | Should -Be 2   # two separate tables, two top borders
        }
    }
}

Describe 'ConvertTo-GenAIStreamLine no-newline chunk' {
    It 'emits nothing and buffers a chunk with no newline' {
        InModuleScope PowerGenAI {
            $r = ConvertTo-GenAIStreamLine -State $null -Text 'partial line no newline'
            @($r.Lines).Count | Should -Be 0
            $r.State.Buf | Should -Be 'partial line no newline'
        }
    }
    It 'emits the completed line once a newline arrives' {
        InModuleScope PowerGenAI {
            $r1 = ConvertTo-GenAIStreamLine -State $null -Text 'hello'
            $r2 = ConvertTo-GenAIStreamLine -State $r1.State -Text " world`n"
            @($r2.Lines).Count | Should -Be 1
            $r2.Lines[0].Text | Should -Be 'hello world'
        }
    }
}
