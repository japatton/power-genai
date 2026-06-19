BeforeAll {
    Import-Module (Join-Path $PSScriptRoot '_helpers\TestHelpers.psm1') -Force -Global
    Import-PowerGenAIForTest
}
Describe 'Get-GenAIInlineSegment' {
    It 'returns one base-color segment for plain text' {
        InModuleScope PowerGenAI {
            $s = @(Get-GenAIInlineSegment -Line 'hello world' -BaseColor 'Gray')
            $s.Count | Should -Be 1
            $s[0].Text | Should -Be 'hello world'
            $s[0].Color | Should -Be 'Gray'
        }
    }
    It 'colors inline code cyan and strips backticks' {
        InModuleScope PowerGenAI {
            $s = @(Get-GenAIInlineSegment -Line 'run `Get-Date` now' -BaseColor 'Gray')
            ($s | ForEach-Object Text) -join '' | Should -Be 'run Get-Date now'
            ($s | Where-Object Color -eq 'Cyan').Text | Should -Be 'Get-Date'
        }
    }
    It 'colors bold white and strips asterisks' {
        InModuleScope PowerGenAI {
            $s = @(Get-GenAIInlineSegment -Line 'a **bold** b' -BaseColor 'Gray')
            ($s | ForEach-Object Text) -join '' | Should -Be 'a bold b'
            ($s | Where-Object Color -eq 'White').Text | Should -Be 'bold'
        }
    }
    It 'colors status glyphs (green/yellow/red)' {
        InModuleScope PowerGenAI {
            $s = @(Get-GenAIInlineSegment -Line ([char]0x2705 + ' ok ' + [char]0x26A0 + ' warn ' + [char]0x274C) -BaseColor 'Gray')
            ($s | Where-Object Color -eq 'Green').Count  | Should -BeGreaterThan 0
            ($s | Where-Object Color -eq 'Yellow').Count | Should -BeGreaterThan 0
            ($s | Where-Object Color -eq 'Red').Count    | Should -BeGreaterThan 0
        }
    }
    It 'does no inline parsing inside a code block' {
        InModuleScope PowerGenAI {
            $s = @(Get-GenAIInlineSegment -Line 'x = `y` + **z**' -BaseColor 'Cyan' -InCodeBlock)
            $s.Count | Should -Be 1
            $s[0].Text | Should -Be 'x = `y` + **z**'
            $s[0].Color | Should -Be 'Cyan'
        }
    }
    It 'treats an unmatched backtick as literal base text' {
        InModuleScope PowerGenAI {
            $s = @(Get-GenAIInlineSegment -Line 'a ` b' -BaseColor 'Gray')
            ($s | ForEach-Object Text) -join '' | Should -Be 'a ` b'
            ($s | Where-Object Color -eq 'Cyan').Count | Should -Be 0
        }
    }
}
