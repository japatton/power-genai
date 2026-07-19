# tests/Private.AppDataRoot.Tests.ps1
BeforeAll {
    Import-Module (Join-Path $PSScriptRoot '_helpers\TestHelpers.psm1') -Force -Global
    Import-PowerGenAIForTest
    $script:origAppData     = $env:APPDATA
    $script:origUserProfile = $env:USERPROFILE
    $script:origHome        = $env:HOME
}
AfterAll {
    foreach ($pair in @(
            @{ Name = 'APPDATA';     Value = $script:origAppData },
            @{ Name = 'USERPROFILE'; Value = $script:origUserProfile },
            @{ Name = 'HOME';        Value = $script:origHome })) {
        if ($null -eq $pair.Value) { Remove-Item ("Env:\" + $pair.Name) -ErrorAction SilentlyContinue }
        else { Set-Item ("Env:\" + $pair.Name) $pair.Value }
    }
}

Describe 'Get-GenAIAppDataRoot' {
    AfterEach {
        foreach ($pair in @(
                @{ Name = 'APPDATA';     Value = $script:origAppData },
                @{ Name = 'USERPROFILE'; Value = $script:origUserProfile },
                @{ Name = 'HOME';        Value = $script:origHome })) {
            if ($null -eq $pair.Value) { Remove-Item ("Env:\" + $pair.Name) -ErrorAction SilentlyContinue }
            else { Set-Item ("Env:\" + $pair.Name) $pair.Value }
        }
    }

    It 'uses APPDATA when it is set (the Windows steady state)' {
        InModuleScope PowerGenAI {
            $env:APPDATA = Join-Path ([IO.Path]::GetTempPath()) 'pgai-appdata'
            Get-GenAIAppDataRoot | Should -Be (Join-Path $env:APPDATA 'PowerGenAI')
        }
    }

    It 'falls back to USERPROFILE when APPDATA is unset' {
        InModuleScope PowerGenAI {
            Remove-Item Env:\APPDATA -ErrorAction SilentlyContinue
            $env:USERPROFILE = Join-Path ([IO.Path]::GetTempPath()) 'pgai-profile'
            Get-GenAIAppDataRoot | Should -Be (Join-Path $env:USERPROFILE 'PowerGenAI')
        }
    }

    It 'falls back to HOME/.config when APPDATA and USERPROFILE are unset (macOS/Linux)' {
        InModuleScope PowerGenAI {
            Remove-Item Env:\APPDATA -ErrorAction SilentlyContinue
            Remove-Item Env:\USERPROFILE -ErrorAction SilentlyContinue
            $env:HOME = Join-Path ([IO.Path]::GetTempPath()) 'pgai-home'
            Get-GenAIAppDataRoot | Should -Be (Join-Path (Join-Path $env:HOME '.config') 'PowerGenAI')
        }
    }

    It 'falls back to the temp dir when no base env var is set' {
        InModuleScope PowerGenAI {
            Remove-Item Env:\APPDATA -ErrorAction SilentlyContinue
            Remove-Item Env:\USERPROFILE -ErrorAction SilentlyContinue
            Remove-Item Env:\HOME -ErrorAction SilentlyContinue
            Get-GenAIAppDataRoot | Should -Be (Join-Path ([IO.Path]::GetTempPath()) 'PowerGenAI')
        }
    }

    It 'never throws and always returns a non-empty rooted path' {
        InModuleScope PowerGenAI {
            $p = Get-GenAIAppDataRoot
            [string]::IsNullOrWhiteSpace($p) | Should -BeFalse
            [IO.Path]::IsPathRooted($p) | Should -BeTrue
        }
    }
}
