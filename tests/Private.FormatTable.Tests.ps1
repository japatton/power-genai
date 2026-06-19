# tests/Private.FormatTable.Tests.ps1
BeforeAll {
    Import-Module (Join-Path $PSScriptRoot '_helpers\TestHelpers.psm1') -Force -Global
    Import-PowerGenAIForTest
}
Describe 'Format-GenAITable' {
    BeforeAll {
        $script:rows = @('| Check | Status |', '| --- | --- |', '| Key | ok |', '| TLS | weak |')
    }
    It 'emits top/header/separator/body/bottom lines' {
        InModuleScope PowerGenAI -Parameters @{ R = $script:rows } {
            param($R)
            $out = @(Format-GenAITable -Rows $R -Width 60)
            $out.Count | Should -Be 6   # top, header, sep, 2 body, bottom
            $out[0].Text | Should -Match '^┌'   # top-left corner
            $out[-1].Text | Should -Match '┘$'  # bottom-right corner
        }
    }
    It 'every output line has the same visible width' {
        InModuleScope PowerGenAI -Parameters @{ R = $script:rows } {
            param($R)
            $out = @(Format-GenAITable -Rows $R -Width 60)
            $w = $out[0].Text.Length
            foreach ($l in $out) { $l.Text.Length | Should -Be $w }
        }
    }
    It 'segments concatenate to the plain Text (invariant)' {
        InModuleScope PowerGenAI -Parameters @{ R = $script:rows } {
            param($R)
            foreach ($l in @(Format-GenAITable -Rows $R -Width 60)) {
                (($l.Segments | ForEach-Object Text) -join '') | Should -Be $l.Text
            }
        }
    }
    It 'preserves header cell text and body content' {
        InModuleScope PowerGenAI -Parameters @{ R = $script:rows } {
            param($R)
            $out = @(Format-GenAITable -Rows $R -Width 60)
            ($out | ForEach-Object Text) -join "`n" | Should -Match 'Check'
            ($out | ForEach-Object Text) -join "`n" | Should -Match 'weak'
        }
    }
    It 'truncates wide cells with an ellipsis to fit width' {
        InModuleScope PowerGenAI {
            $rows = @('| A | B |', '|---|---|', ('| ' + ('x' * 200) + ' | y |'))
            $out = @(Format-GenAITable -Rows $rows -Width 30)
            $out[0].Text.Length | Should -BeLessOrEqual 30
            (($out | ForEach-Object Text) -join '') | Should -Match ([char]0x2026)  # ellipsis present
        }
    }
    It 'uses table-border and table-header roles' {
        InModuleScope PowerGenAI -Parameters @{ R = $script:rows } {
            param($R)
            $out = @(Format-GenAITable -Rows $R -Width 60)
            # the top border line's single segment is the table-border role
            $out[0].Segments[0].Color | Should -Be 'table-border'
            # the header row contains at least one table-header-colored cell segment
            ($out[1].Segments | Where-Object Color -eq 'table-header').Count | Should -BeGreaterThan 0
        }
    }
    It 'falls back to ASCII borders with -Ascii' {
        InModuleScope PowerGenAI -Parameters @{ R = $script:rows } {
            param($R)
            $out = @(Format-GenAITable -Rows $R -Width 60 -Ascii)
            $out[0].Text | Should -Match '^\+'
            ($out | ForEach-Object Text) -join '' | Should -Not -Match '┌'
        }
    }
}
