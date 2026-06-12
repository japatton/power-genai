BeforeAll {
    Import-Module (Join-Path $PSScriptRoot '_helpers\TestHelpers.psm1') -Force -Global
    Import-PowerGenAIForTest
}

Describe 'ConvertTo-GenAITuiCapturedLine' {
    BeforeAll {
        InModuleScope PowerGenAI {
            function script:New-InfoRecord {
                param([string]$Message, $Color = $null, [bool]$NoNewline = $false)
                $msg = [System.Management.Automation.HostInformationMessage]::new()
                $msg.Message = $Message
                if ($null -ne $Color) { $msg.ForegroundColor = [System.ConsoleColor]$Color }
                $msg.NoNewline = $NoNewline
                [System.Management.Automation.InformationRecord]::new($msg, 'test')
            }
        }
    }
    It 'recovers the Write-Host foreground color' {
        InModuleScope PowerGenAI {
            $lines = @(ConvertTo-GenAITuiCapturedLine -Captured @((New-InfoRecord -Message 'hello' -Color 'Cyan')))
            $lines.Count | Should -Be 1
            $lines[0].Text | Should -Be 'hello'
            $lines[0].Color | Should -Be 'Cyan'
        }
    }
    It 'defaults to Gray when no color was set' {
        InModuleScope PowerGenAI {
            $lines = @(ConvertTo-GenAITuiCapturedLine -Captured @((New-InfoRecord -Message 'plain')))
            $lines[0].Color | Should -Be 'Gray'
        }
    }
    It 'merges NoNewline fragments into one line, first color wins' {
        InModuleScope PowerGenAI {
            $cap = @(
                (New-InfoRecord -Message 'red-' -Color 'Red' -NoNewline $true),
                (New-InfoRecord -Message 'tail' -Color 'White')
            )
            $lines = @(ConvertTo-GenAITuiCapturedLine -Captured $cap)
            $lines.Count | Should -Be 1
            $lines[0].Text | Should -Be 'red-tail'
            $lines[0].Color | Should -Be 'Red'
        }
    }
    It 'splits embedded newlines into separate lines' {
        InModuleScope PowerGenAI {
            $lines = @(ConvertTo-GenAITuiCapturedLine -Captured @((New-InfoRecord -Message "a`nb" -Color 'Yellow')))
            $lines.Count | Should -Be 2
            $lines[0].Text | Should -Be 'a'
            $lines[1].Text | Should -Be 'b'
            $lines[1].Color | Should -Be 'Yellow'
        }
    }
    It 'renders a Write-Host empty string as one empty line' {
        InModuleScope PowerGenAI {
            $lines = @(ConvertTo-GenAITuiCapturedLine -Captured @((New-InfoRecord -Message '')))
            $lines.Count | Should -Be 1
            $lines[0].Text | Should -Be ''
        }
    }
    It 'maps error records to Red lines' {
        InModuleScope PowerGenAI {
            $err = [System.Management.Automation.ErrorRecord]::new([System.Exception]::new('boom happened'), 'id', 'NotSpecified', $null)
            $lines = @(ConvertTo-GenAITuiCapturedLine -Captured @($err))
            @($lines | Where-Object { $_.Color -eq 'Red' -and $_.Text -match 'boom happened' }).Count | Should -BeGreaterThan 0
        }
    }
    It 'maps warning records to Yellow lines' {
        InModuleScope PowerGenAI {
            $w = [System.Management.Automation.WarningRecord]::new('careful now')
            $lines = @(ConvertTo-GenAITuiCapturedLine -Captured @($w))
            $lines[0].Text | Should -Be 'careful now'
            $lines[0].Color | Should -Be 'Yellow'
        }
    }
    It 'skips verbose and debug records' {
        InModuleScope PowerGenAI {
            $cap = @(
                [System.Management.Automation.VerboseRecord]::new('v-noise'),
                [System.Management.Automation.DebugRecord]::new('d-noise')
            )
            @(ConvertTo-GenAITuiCapturedLine -Captured $cap).Count | Should -Be 0
        }
    }
    It 'renders plain pipeline objects via Out-String in Gray, dropping trailing blanks' {
        InModuleScope PowerGenAI {
            $lines = @(ConvertTo-GenAITuiCapturedLine -Captured @('a string', 42))
            @($lines | Where-Object { $_.Text -match 'a string' }).Count | Should -Be 1
            @($lines | Where-Object { $_.Text -match '42' }).Count | Should -Be 1
            ($lines | ForEach-Object { $_.Color } | Select-Object -Unique) | Should -Be 'Gray'
        }
    }
    It 'flushes a trailing NoNewline fragment at the end' {
        InModuleScope PowerGenAI {
            $lines = @(ConvertTo-GenAITuiCapturedLine -Captured @((New-InfoRecord -Message 'dangling' -Color 'Green' -NoNewline $true)))
            $lines.Count | Should -Be 1
            $lines[0].Text | Should -Be 'dangling'
            $lines[0].Color | Should -Be 'Green'
        }
    }
    It 'returns empty for an empty capture' {
        InModuleScope PowerGenAI {
            @(ConvertTo-GenAITuiCapturedLine -Captured @()).Count | Should -Be 0
        }
    }
}
