BeforeAll {
    Import-Module (Join-Path $PSScriptRoot '_helpers\TestHelpers.psm1') -Force -Global
    Import-PowerGenAIForTest
}

Describe 'ConvertTo-GenAISixel' {
    It 'encodes a 2x2 two-color bitmap to the exact golden string' {
        InModuleScope PowerGenAI {
            $e = [char]27
            $s = ConvertTo-GenAISixel -Bitmap @('RC', '.R') -Palette @{ R = @(255, 0, 0); C = @(0, 255, 0) } -Scale 1
            $golden = $e + 'P0;1;0q' + '"1;1;2;2' + '#0;2;0;100;0' + '#1;2;100;0;0' + '#0?@$#1@A' + $e + '\'
            $s | Should -Be $golden
        }
    }
    It 'scales each cell to Scale x Scale pixels (raster attributes reflect it)' {
        InModuleScope PowerGenAI {
            $s = ConvertTo-GenAISixel -Bitmap @('R') -Palette @{ R = @(255, 0, 0) } -Scale 4
            $s | Should -Match ([regex]::Escape('"1;1;4;4'))
        }
    }
    It 'run-length encodes long runs' {
        InModuleScope PowerGenAI {
            $s = ConvertTo-GenAISixel -Bitmap @('RRRRRRRRRR') -Palette @{ R = @(255, 0, 0) } -Scale 1
            $s | Should -Match '!10'
        }
    }
    It 'separates 6-row bands with a dash' {
        InModuleScope PowerGenAI {
            $rows = @('R', 'R', 'R', 'R', 'R', 'R', 'R')   # 7 rows -> 2 bands
            $s = ConvertTo-GenAISixel -Bitmap $rows -Palette @{ R = @(255, 0, 0) } -Scale 1
            $s | Should -Match '-'
        }
    }
    It 'skips colors absent from a band and ends with the string terminator' {
        InModuleScope PowerGenAI {
            $e = [char]27
            $s = ConvertTo-GenAISixel -Bitmap @('R.', '.R') -Palette @{ R = @(255, 0, 0); C = @(0, 255, 0) } -Scale 1
            $s | Should -Not -Match ([regex]::Escape('#0' + '?'))   # C (index 0) has no pixels: no data section
            $s.EndsWith($e + '\') | Should -BeTrue
        }
    }
}

Describe 'Get-GenAITuiLogo' {
    It 'returns the cached mascot sixel with structural integrity' {
        InModuleScope PowerGenAI {
            $e = [char]27
            $script:genAITuiLogoSixel = $null
            $logo = Get-GenAITuiLogo
            $logo.Cols | Should -Be 13
            $logo.Sixel.StartsWith($e + 'P0;1;0q') | Should -BeTrue
            $logo.Sixel | Should -Match ([regex]::Escape('"1;1;96;56'))
            ([regex]::Matches($logo.Sixel, '#\d;2;')).Count | Should -Be 3
            $logo.Sixel.EndsWith($e + '\') | Should -BeTrue
            (Get-GenAITuiLogo).Sixel | Should -Be $logo.Sixel   # cached: same string
        }
    }
    It 'encodes the cyan/magenta palette values' {
        InModuleScope PowerGenAI {
            $script:genAITuiLogoSixel = $null
            $s = (Get-GenAITuiLogo).Sixel
            $s | Should -Match ([regex]::Escape('#0;2;23;76;83'))    # C  cyan #3BC2D4
            $s | Should -Match ([regex]::Escape('#1;2;53;50;77'))    # G  blend #887FC4
            $s | Should -Match ([regex]::Escape('#2;2;83;23;71'))    # R  magenta #D43BB4
        }
    }
}
