# tests/Private.HeaderPanel.Tests.ps1
BeforeAll {
    Import-Module (Join-Path $PSScriptRoot '_helpers\TestHelpers.psm1') -Force -Global
    Import-PowerGenAIForTest
}
Describe 'Format-GenAITuiHeaderPanel' {
    BeforeEach {
        InModuleScope PowerGenAI {
            $script:hp = @{ Version='2.0.0'; Model='opus-4-8'; StreamOn=$true; JsonMode='?'; Turns=3; Tokens=0; LastTurnSeconds=$null; BatteryText=''; BatteryRole=''; Clock='14:32' }
            $script:cm = @{ 'header-title'='96'; 'header-meta'='90'; 'separator'='90'; 'glyph-ok'='92'; 'notice-error'='91' }
        }
    }
    It 'returns exactly 6 rows each padded to the width' {
        InModuleScope PowerGenAI {
            $rows = @(Format-GenAITuiHeaderPanel -Header $script:hp -Width 70 -ColorMap $script:cm -LogoCols 10)
            $rows.Count | Should -Be 6
            $e = [char]27
            foreach ($r in $rows) { ($r -replace "$e\[[0-9;]*m", '').Length | Should -Be 70 }
        }
    }
    It 'puts the wordmark and clock in the titlebar with box corners' {
        InModuleScope PowerGenAI {
            $rows = @(Format-GenAITuiHeaderPanel -Header $script:hp -Width 70 -ColorMap $script:cm -LogoCols 10)
            $e = [char]27
            $r0 = $rows[0] -replace "$e\[[0-9;]*m", ''
            $r0 | Should -Match 'PowerGenAI v2\.0\.0'
            $r0 | Should -Match '14:32'
            $r0.Substring(0,1) | Should -Be ([char]0x250C)   # ┌
            $r0.Substring(69,1) | Should -Be ([char]0x2510)  # ┐
            ($rows[5] -replace "$e\[[0-9;]*m", '').Substring(0,1) | Should -Be ([char]0x2514)  # └
        }
    }
    It 'draws the inner logo box and the info beside it' {
        InModuleScope PowerGenAI {
            $rows = @(Format-GenAITuiHeaderPanel -Header $script:hp -Width 70 -ColorMap $script:cm -LogoCols 10)
            $e = [char]27
            $joined = ($rows | ForEach-Object { $_ -replace "$e\[[0-9;]*m", '' }) -join "`n"
            $joined | Should -Match ([char]0x250C + [char]0x2500)   # an inner ┌─ somewhere in rows 1..4
            $joined | Should -Match 'Model: opus-4-8'
            $joined | Should -Match 'turns 3'
        }
    }
    It 'colors the battery span with its level role' {
        InModuleScope PowerGenAI {
            $script:hp.Tokens = 1200; $script:hp.BatteryText = '87%'; $script:hp.BatteryRole = 'glyph-ok'
            $rows = @(Format-GenAITuiHeaderPanel -Header $script:hp -Width 70 -ColorMap $script:cm -LogoCols 10)
            $e = [char]27
            ($rows -join "`n") | Should -Match ([regex]::Escape("$e[92m") + '87%')
        }
    }
    It 'falls back to the ASCII mascot when LogoCols is 0' {
        InModuleScope PowerGenAI {
            $rows = @(Format-GenAITuiHeaderPanel -Header $script:hp -Width 70 -ColorMap $script:cm -LogoCols 0)
            $e = [char]27
            (($rows | ForEach-Object { $_ -replace "$e\[[0-9;]*m", '' }) -join "`n") | Should -Match '\[~_~\]'
        }
    }
    It 'degrades to a single-line title (still 6 rows) when too narrow' {
        InModuleScope PowerGenAI {
            $rows = @(Format-GenAITuiHeaderPanel -Header $script:hp -Width 40 -ColorMap $script:cm -LogoCols 10)
            $rows.Count | Should -Be 6
            $e = [char]27
            ($rows[0] -replace "$e\[[0-9;]*m", '') | Should -Match 'PowerGenAI'
            foreach ($r in $rows) { ($r -replace "$e\[[0-9;]*m", '').Length | Should -Be 40 }
        }
    }
}
