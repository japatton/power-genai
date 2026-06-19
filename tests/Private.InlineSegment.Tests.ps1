BeforeAll {
    Import-Module (Join-Path $PSScriptRoot '_helpers\TestHelpers.psm1') -Force -Global
    Import-PowerGenAIForTest
}
Describe 'Get-GenAIInlineSegment (roles)' {
    It 'returns one base-role segment for plain text' {
        InModuleScope PowerGenAI {
            $s = @(Get-GenAIInlineSegment -Line 'hello world' -BaseRole 'text')
            $s.Count | Should -Be 1; $s[0].Text | Should -Be 'hello world'; $s[0].Color | Should -Be 'text'
        }
    }
    It 'inline code uses the code role and strips backticks' {
        InModuleScope PowerGenAI {
            $s = @(Get-GenAIInlineSegment -Line 'run `Get-Date` now' -BaseRole 'text')
            ($s | ForEach-Object Text) -join '' | Should -Be 'run Get-Date now'
            ($s | Where-Object Color -eq 'code').Text | Should -Be 'Get-Date'
        }
    }
    It 'bold uses the bold role' {
        InModuleScope PowerGenAI {
            ($(@(Get-GenAIInlineSegment -Line 'a **b** c' -BaseRole 'text') | Where-Object Color -eq 'bold').Text) | Should -Be 'b'
        }
    }
    It 'glyphs use glyph roles' {
        InModuleScope PowerGenAI {
            $s = @(Get-GenAIInlineSegment -Line ([char]0x2705 + ' ' + [char]0x26A0 + ' ' + [char]0x274C) -BaseRole 'text')
            ($s | Where-Object Color -eq 'glyph-ok').Count   | Should -BeGreaterThan 0
            ($s | Where-Object Color -eq 'glyph-warn').Count | Should -BeGreaterThan 0
            ($s | Where-Object Color -eq 'glyph-err').Count  | Should -BeGreaterThan 0
        }
    }
    It 'in a code block returns one base-role segment unparsed' {
        InModuleScope PowerGenAI {
            $s = @(Get-GenAIInlineSegment -Line 'x = `y`' -BaseRole 'code' -InCodeBlock)
            $s.Count | Should -Be 1; $s[0].Color | Should -Be 'code'
        }
    }
    It 'treats an unmatched backtick as literal base text (no code segment)' {
        InModuleScope PowerGenAI {
            $s = @(Get-GenAIInlineSegment -Line 'a `b' -BaseRole 'text')
            ($s | ForEach-Object Text) -join '' | Should -Be 'a `b'
            ($s | Where-Object Color -eq 'code').Count | Should -Be 0
        }
    }
}
