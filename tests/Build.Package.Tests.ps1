# The IL5 deploy boundary used to be a paragraph in CLAUDE.md and a hand copy. These tests pin the
# three things that now read one definition of it (Get-GenAIDeployBoundary): the Package task, the
# /doctor check, and a drift guard over the repository's own top level.
#
# The Package test runs build.ps1 for real, which spawns one child pwsh to import the staged copy -
# a bounded, hermetic exception to "never hit the real host" (see CLAUDE.md, Test conventions). It
# writes only under TestDrive.

BeforeAll {
    Import-Module (Join-Path $PSScriptRoot '_helpers\TestHelpers.psm1') -Force -Global
    Import-PowerGenAIForTest
    $script:repoRoot = Split-Path $PSScriptRoot -Parent
}

Describe 'Get-GenAIDeployBoundary' {
    It 'ships exactly the set CLAUDE.md documents' {
        InModuleScope PowerGenAI {
            $b = Get-GenAIDeployBoundary
            ($b.Ship | Sort-Object) -join ',' | Should -Be 'Gauntlet,PowerGenAI.psd1,PowerGenAI.psm1,Private,Public,Roles,Skills'
        }
    }

    It 'never lists one name as both shipped and dev-only' {
        InModuleScope PowerGenAI {
            $b = Get-GenAIDeployBoundary
            @($b.Ship | Where-Object { $b.DevOnly -contains $_ -or $b.Runtime -contains $_ }) | Should -BeNullOrEmpty
        }
    }

    It 'classifies every tracked top-level item in the repository' -Skip:(-not (Get-Command git -ErrorAction SilentlyContinue)) {
        # Drift guard: add a directory at the top level and you must decide, here, whether it ships.
        # Without this a new folder the module loads from would be silently left out of the package.
        $tracked = @(& git -C $script:repoRoot ls-files 2>$null | ForEach-Object { ($_ -split '/')[0] } | Sort-Object -Unique)
        if ($LASTEXITCODE -ne 0 -or $tracked.Count -eq 0) { Set-ItResult -Skipped -Because 'not a git checkout'; return }
        $b = InModuleScope PowerGenAI { Get-GenAIDeployBoundary }
        $known = @($b.Ship) + @($b.DevOnly) + @($b.Runtime)
        $unclassified = @($tracked | Where-Object { $known -notcontains $_ })
        $unclassified | Should -BeNullOrEmpty -Because "add each of these to Ship or DevOnly in Private/Get-GenAIDeployBoundary.ps1: $($unclassified -join ', ')"
    }
}

Describe 'Test-GenAIDeployBoundary' {
    It 'reports nothing for a root holding only shipped files, runtime logs and an unrelated file' {
        InModuleScope PowerGenAI {
            $root = Join-Path $TestDrive 'clean'
            foreach ($d in 'Public', 'Private', 'Logs') { $null = New-Item -ItemType Directory -Path (Join-Path $root $d) -Force }
            Set-Content -LiteralPath (Join-Path $root 'PowerGenAI.psd1') -Value '@{}'
            Set-Content -LiteralPath (Join-Path $root 'operator-notes.txt') -Value 'mine'
            @(Test-GenAIDeployBoundary -Root $root) | Should -BeNullOrEmpty
        }
    }

    It 'names each dev-only item it finds, including hidden ones' {
        InModuleScope PowerGenAI {
            $root = Join-Path $TestDrive 'leaky'
            foreach ($d in 'Public', 'tests', '.forgejo') { $null = New-Item -ItemType Directory -Path (Join-Path $root $d) -Force }
            Set-Content -LiteralPath (Join-Path $root 'build.ps1') -Value '# dev'
            Set-Content -LiteralPath (Join-Path $root 'CLAUDE.md') -Value '# dev'
            (@(Test-GenAIDeployBoundary -Root $root) -join ',') | Should -Be '.forgejo,build.ps1,CLAUDE.md,tests'
        }
    }

    It 'never throws on a root that does not exist' {
        InModuleScope PowerGenAI {
            { Test-GenAIDeployBoundary -Root (Join-Path $TestDrive 'nope') } | Should -Not -Throw
            @(Test-GenAIDeployBoundary -Root (Join-Path $TestDrive 'nope')) | Should -BeNullOrEmpty
        }
    }
}

Describe '/doctor reports the deploy boundary' {
    BeforeEach {
        $script:savedProfile = $env:POWERGENAI_PROFILE
        InModuleScope PowerGenAI {
            $script:docLines = [System.Collections.Generic.List[string]]::new()
            Mock Write-Host { $script:docLines.Add([string]$Object) }
            Mock Get-GenAISessionList { @() }
        }
    }
    AfterEach { $env:POWERGENAI_PROFILE = $script:savedProfile }

    It 'warns under il5 when dev-only files sit beside the module' {
        $env:POWERGENAI_PROFILE = $null
        InModuleScope PowerGenAI {
            Mock Test-GenAIDeployBoundary { @('build.ps1', 'tests') }
            Get-GenAIDoctor
            @($script:docLines | Where-Object { $_ -match '\[WARN\] Deploy boundary: .*build\.ps1, tests' }).Count | Should -Be 1
        }
    }

    It 'reports OK under il5 when only shipped files are present' {
        $env:POWERGENAI_PROFILE = $null
        InModuleScope PowerGenAI {
            Mock Test-GenAIDeployBoundary { @() }
            Get-GenAIDoctor
            @($script:docLines | Where-Object { $_ -match '\[OK\] Deploy boundary' }).Count | Should -Be 1
        }
    }

    It 'says nothing about it under the open profile' {
        $env:POWERGENAI_PROFILE = 'open'
        InModuleScope PowerGenAI {
            Mock Test-GenAIDeployBoundary { @('build.ps1') }
            Get-GenAIDoctor
            @($script:docLines | Where-Object { $_ -match 'Deploy boundary' }).Count | Should -Be 0
            Should -Invoke Test-GenAIDeployBoundary -Times 0 -Exactly
        }
    }
}

Describe 'build.ps1 -Task Package' {
    BeforeAll {
        $script:out = Join-Path $TestDrive 'dist'
        # A pre-existing file in the output directory must survive: Package deletes nothing there
        # except the archive it is about to replace.
        $null = New-Item -ItemType Directory -Path $script:out -Force
        Set-Content -LiteralPath (Join-Path $script:out 'keep-me.txt') -Value 'untouched'

        $pwshExe = (Get-Process -Id $PID).Path
        $script:buildOutput = & $pwshExe -NoProfile -NonInteractive -File (Join-Path $script:repoRoot 'build.ps1') -Task Package -OutputPath $script:out 2>&1
        $script:buildExit = $LASTEXITCODE

        $script:version = [string](Import-PowerShellDataFile -LiteralPath (Join-Path $script:repoRoot 'PowerGenAI.psd1')).ModuleVersion
        $script:zip = Join-Path $script:out "PowerGenAI-$($script:version).zip"
        $script:manifest = Join-Path $script:out "PowerGenAI-$($script:version).manifest.txt"
        $script:expanded = Join-Path $TestDrive 'expanded'
        if (Test-Path -LiteralPath $script:zip) { Expand-Archive -LiteralPath $script:zip -DestinationPath $script:expanded -Force }
    }

    It 'succeeds and writes a versioned archive and manifest' {
        $script:buildExit | Should -Be 0 -Because (($script:buildOutput | Out-String).Trim())
        $script:zip | Should -Exist
        $script:manifest | Should -Exist
    }

    It 'expands to a single PowerGenAI folder, ready to drop into a Modules directory' {
        @(Get-ChildItem -LiteralPath $script:expanded -Force).Name | Should -Be @('PowerGenAI')
        Join-Path $script:expanded 'PowerGenAI' 'PowerGenAI.psd1' | Should -Exist
    }

    It 'contains exactly the ship set at its top level - nothing dev-only, nothing extra' {
        $b = InModuleScope PowerGenAI { Get-GenAIDeployBoundary }
        $top = @(Get-ChildItem -LiteralPath (Join-Path $script:expanded 'PowerGenAI') -Force).Name | Sort-Object
        ($top -join ',') | Should -Be (($b.Ship | Sort-Object) -join ',')
    }

    It 'carries every shipped file, byte for byte' {
        $b = InModuleScope PowerGenAI { Get-GenAIDeployBoundary }
        $source = foreach ($name in $b.Ship) {
            $p = Join-Path $script:repoRoot $name
            if (Test-Path -LiteralPath $p -PathType Container) { Get-ChildItem -LiteralPath $p -Recurse -File } else { Get-Item -LiteralPath $p }
        }
        $packaged = @(Get-ChildItem -LiteralPath (Join-Path $script:expanded 'PowerGenAI') -Recurse -File)
        $packaged.Count | Should -Be @($source).Count
        foreach ($f in $source) {
            $rel = [IO.Path]::GetRelativePath($script:repoRoot, $f.FullName)
            $twin = Join-Path $script:expanded 'PowerGenAI' $rel
            $twin | Should -Exist
            (Get-FileHash -LiteralPath $twin).Hash | Should -Be (Get-FileHash -LiteralPath $f.FullName).Hash -Because $rel
        }
    }

    It 'lists every file with its checksum in the manifest, plus the archive''s own' {
        $text = Get-Content -LiteralPath $script:manifest
        $text[0] | Should -Be "PowerGenAI $($script:version)"
        ($text | Where-Object { $_ -like 'sha256:*' }) | Should -Match ((Get-FileHash -LiteralPath $script:zip -Algorithm SHA256).Hash.ToLower())
        $entries = @($text | Where-Object { $_ -match '^[0-9a-f]{64}  PowerGenAI/' })
        $entries.Count | Should -Be @(Get-ChildItem -LiteralPath (Join-Path $script:expanded 'PowerGenAI') -Recurse -File).Count
        $psd1 = $entries | Where-Object { $_ -match '  PowerGenAI/PowerGenAI\.psd1$' }
        $psd1 | Should -Match (Get-FileHash -LiteralPath (Join-Path $script:repoRoot 'PowerGenAI.psd1') -Algorithm SHA256).Hash.ToLower()
    }

    It 'leaves other files in the output directory alone and no staging directory behind' {
        Get-Content -LiteralPath (Join-Path $script:out 'keep-me.txt') | Should -Be 'untouched'
        @(Get-ChildItem -LiteralPath $script:out -Force).Count | Should -Be 3
    }
}
