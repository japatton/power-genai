BeforeAll {
    Import-Module (Join-Path $PSScriptRoot '_helpers\TestHelpers.psm1') -Force -Global
    Import-PowerGenAIForTest
}

Describe 'Save-GenAIScreenshot (/screenshot)' {
    BeforeEach { InModuleScope PowerGenAI { $script:genAISessionWorkingDir = $null } }

    It 'is registered as /screenshot' {
        InModuleScope PowerGenAI { $script:GenAISlashCommands.ContainsKey('screenshot') | Should -BeTrue }
    }

    It 'clip mode copies to the clipboard and writes no file' {
        InModuleScope PowerGenAI {
            Mock Copy-GenAIScreenToClipboard { }
            Mock Save-GenAIScreenBitmap { }
            Mock Write-Host { }
            Save-GenAIScreenshot -CommandInput 'clip'
            Should -Invoke Copy-GenAIScreenToClipboard -Times 1 -Exactly
            Should -Invoke Save-GenAIScreenBitmap -Times 0 -Exactly
            Should -Invoke Write-Host -ParameterFilter { $Object -match 'copied to the clipboard' }
        }
    }

    It 'file mode captures to the resolved path and creates the parent dir' {
        InModuleScope PowerGenAI -Parameters @{ TD = $TestDrive } {
            param($TD)
            $dest = Join-Path $TD 'sub\shot.png'
            Mock Save-GenAIScreenBitmap { }
            Mock Write-Host { }
            Save-GenAIScreenshot -CommandInput $dest
            Should -Invoke Save-GenAIScreenBitmap -Times 1 -Exactly -ParameterFilter { $Path -eq $dest }
            (Test-Path -LiteralPath (Split-Path $dest -Parent)) | Should -BeTrue
            Should -Invoke Write-Host -ParameterFilter { $Object -match 'Screenshot saved to' }
        }
    }

    It 'reports failure (red line, no success) when capture throws' {
        InModuleScope PowerGenAI -Parameters @{ TD = $TestDrive } {
            param($TD)
            $dest = Join-Path $TD 'shot.png'
            Mock Save-GenAIScreenBitmap { throw 'gdi boom' }
            Mock Write-Host { }
            Save-GenAIScreenshot -CommandInput $dest
            Should -Invoke Write-Host -ParameterFilter { $Object -match 'Screenshot failed' }
            Should -Invoke Write-Host -Times 0 -Exactly -ParameterFilter { $Object -match 'Screenshot saved to' }
        }
    }

    It 'defaults to the session working dir when no arg is given' {
        InModuleScope PowerGenAI {
            $dir = (Get-Item $TestDrive).FullName
            $script:genAISessionWorkingDir = $dir
            Mock Save-GenAIScreenBitmap { }
            Mock Write-Host { }
            Save-GenAIScreenshot -CommandInput ''
            Should -Invoke Save-GenAIScreenBitmap -Times 1 -Exactly -ParameterFilter { $Path -like (Join-Path $dir 'shot-*.png') }
        }
    }
}
