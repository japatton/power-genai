# tests/Private.SafeNamePath.Tests.ps1
# Resolve-GenAISafeNamePath + the legacy-name fallback at every by-name lookup site.
# 'cafe-notes' spelled with an accented e is the canonical case: it used to sanitize to 'caf-notes',
# so a directory or file created before the Unicode change must still be found under that spelling.
BeforeAll {
    Import-Module (Join-Path $PSScriptRoot '_helpers\TestHelpers.psm1') -Force -Global
    Import-PowerGenAIForTest
}

Describe 'Resolve-GenAISafeNamePath' {
    BeforeEach {
        $script:root = Join-Path $TestDrive ([guid]::NewGuid().ToString('N'))
        New-Item -ItemType Directory -Path $script:root -Force | Out-Null
        # 'cafe' with U+00E9; legacy spelling of the same name is 'caf-notes'.
        $script:accented = 'caf' + [string][char]0xE9 + '-notes'
    }

    It 'returns the current spelling when nothing exists on disk' {
        InModuleScope PowerGenAI -Parameters @{ R = $script:root; N = $script:accented } {
            param($R, $N)
            Resolve-GenAISafeNamePath -Root $R -Name $N | Should -Be (Join-Path $R $N)
        }
    }
    It 'returns the legacy spelling when only the legacy path exists' {
        InModuleScope PowerGenAI -Parameters @{ R = $script:root; N = $script:accented } {
            param($R, $N)
            New-Item -ItemType Directory -Path (Join-Path $R 'caf-notes') -Force | Out-Null
            Resolve-GenAISafeNamePath -Root $R -Name $N | Should -Be (Join-Path $R 'caf-notes')
        }
    }
    It 'prefers the current spelling when both exist' {
        InModuleScope PowerGenAI -Parameters @{ R = $script:root; N = $script:accented } {
            param($R, $N)
            New-Item -ItemType Directory -Path (Join-Path $R 'caf-notes') -Force | Out-Null
            New-Item -ItemType Directory -Path (Join-Path $R $N) -Force | Out-Null
            Resolve-GenAISafeNamePath -Root $R -Name $N | Should -Be (Join-Path $R $N)
        }
    }
    It 'creates nothing on disk' {
        InModuleScope PowerGenAI -Parameters @{ R = $script:root; N = $script:accented } {
            param($R, $N)
            [void](Resolve-GenAISafeNamePath -Root $R -Name $N)
            @(Get-ChildItem -LiteralPath $R -Force).Count | Should -Be 0
        }
    }
    It 'returns the plain sanitized path for an all-ASCII name' {
        InModuleScope PowerGenAI -Parameters @{ R = $script:root } {
            param($R)
            Resolve-GenAISafeNamePath -Root $R -Name 'My Proj' | Should -Be (Join-Path $R 'My-Proj')
        }
    }
    It 'appends a suffix before probing, for file-shaped stores' {
        InModuleScope PowerGenAI -Parameters @{ R = $script:root; N = $script:accented } {
            param($R, $N)
            Set-Content -LiteralPath (Join-Path $R 'caf-notes.md') -Value 'x'
            Resolve-GenAISafeNamePath -Root $R -Name $N -Suffix '.md' | Should -Be (Join-Path $R 'caf-notes.md')
        }
    }
    It 'uses the task sanitizer under -Kind task' {
        InModuleScope PowerGenAI -Parameters @{ R = $script:root } {
            param($R)
            Resolve-GenAISafeNamePath -Root $R -Name '***' -Kind task | Should -Be (Join-Path $R 'task')
            Resolve-GenAISafeNamePath -Root $R -Name '***'            | Should -Be (Join-Path $R 'session')
        }
    }
    It 'falls back for a task directory written under the legacy spelling' {
        InModuleScope PowerGenAI -Parameters @{ R = $script:root } {
            param($R)
            $n = 'caf' + [string][char]0xE9 + '-task'
            New-Item -ItemType Directory -Path (Join-Path $R 'caf-task') -Force | Out-Null
            Resolve-GenAISafeNamePath -Root $R -Name $n -Kind task | Should -Be (Join-Path $R 'caf-task')
        }
    }
}

Describe 'Legacy-name fallback at the by-name lookup sites' {
    BeforeEach {
        $script:root = Join-Path $TestDrive ([guid]::NewGuid().ToString('N'))
        New-Item -ItemType Directory -Path $script:root -Force | Out-Null
        $script:accented = 'caf' + [string][char]0xE9 + '-notes'
    }

    It 'Import-GenAISession finds a session stored under the legacy directory name' {
        InModuleScope PowerGenAI -Parameters @{ R = $script:root; N = $script:accented } {
            param($R, $N)
            $legacyDir = Join-Path $R 'caf-notes'
            New-Item -ItemType Directory -Path $legacyDir -Force | Out-Null
            (@{ Name = $N; WorkingDir = 'C:\w'; Messages = @(@{ role = 'user'; content = 'hi' }) } | ConvertTo-Json -Depth 6) |
                Set-Content -LiteralPath (Join-Path $legacyDir 'session.json') -Encoding UTF8
            $rec = Import-GenAISession -Name $N -Root $R
            $rec | Should -Not -BeNullOrEmpty
            $rec.Name | Should -Be $N
            @($rec.Messages).Count | Should -Be 1
        }
    }
    It 'Save-GenAISession writes back into the legacy directory instead of forking the record' {
        InModuleScope PowerGenAI -Parameters @{ R = $script:root; N = $script:accented } {
            param($R, $N)
            $legacyDir = Join-Path $R 'caf-notes'
            New-Item -ItemType Directory -Path $legacyDir -Force | Out-Null
            (@{ Name = $N; Messages = @() } | ConvertTo-Json -Depth 6) |
                Set-Content -LiteralPath (Join-Path $legacyDir 'session.json') -Encoding UTF8
            Save-GenAISession -Session @{ Name = $N; Messages = @(@{ role = 'user'; content = 'later' }) } -Root $R
            @(Get-ChildItem -LiteralPath $R -Directory).Count | Should -Be 1
            (Get-Content -LiteralPath (Join-Path $legacyDir 'session.json') -Raw) | Should -Match 'later'
        }
    }
    It 'Get-GenAICheckpointPath points into the legacy session directory' {
        InModuleScope PowerGenAI -Parameters @{ R = $script:root; N = $script:accented } {
            param($R, $N)
            New-Item -ItemType Directory -Path (Join-Path $R 'caf-notes') -Force | Out-Null
            Get-GenAICheckpointPath -SessionName $N -Root $R |
                Should -Be (Join-Path (Join-Path $R 'caf-notes') 'checkpoints')
        }
    }
    It 'Save-GenAIMemory updates the legacy-named file in place instead of adding a second one' {
        InModuleScope PowerGenAI -Parameters @{ R = $script:root; N = $script:accented } {
            param($R, $N)
            $globalDir = Join-Path $R 'global'
            New-Item -ItemType Directory -Path $globalDir -Force | Out-Null
            $legacyFile = Join-Path $globalDir 'caf-notes.md'
            (ConvertTo-GenAIMemoryFile -Memory @{
                Name = $N; Description = 'old'; Type = 'user'; Triggers = @()
                Source = 'human'; Created = 'c'; Updated = 'u'; Body = 'first body'
            }) | Set-Content -LiteralPath $legacyFile -Encoding UTF8

            $p = Save-GenAIMemory -Root $R -Scope global -Memory @{
                Name = $N; Description = 'new'; Type = 'user'; Triggers = @()
                Source = 'human'; Created = 'c'; Updated = 'u2'; Body = 'second body'
            }
            $p | Should -Be $legacyFile
            @(Get-ChildItem -LiteralPath $globalDir -Filter '*.md' -File).Count | Should -Be 1
            $l = @(Get-GenAIMemoryList -Root $R -WorkingDir 'C:\w')
            $l.Count | Should -Be 1
            $l[0].Body | Should -Be 'second body'
        }
    }
    It 'Get-GenAIMemoryPath keeps a workspace whose path sanitized differently before' {
        InModuleScope PowerGenAI -Parameters @{ R = $script:root } {
            param($R)
            $wd = 'C:\dev\caf' + [string][char]0xE9      # legacy: 'C-dev-caf'
            $legacyWs = Join-Path (Join-Path $R 'workspaces') 'C-dev-caf'
            New-Item -ItemType Directory -Path $legacyWs -Force | Out-Null
            Get-GenAIMemoryPath -Scope workspace -WorkingDir $wd -Root $R | Should -Be $legacyWs
        }
    }
    It 'Import-GenAITask and Add-GenAITaskAuditRecord share the legacy task directory' {
        InModuleScope PowerGenAI -Parameters @{ R = $script:root } {
            param($R)
            $n = 'caf' + [string][char]0xE9 + '-task'
            $legacyDir = Join-Path $R 'caf-task'
            New-Item -ItemType Directory -Path $legacyDir -Force | Out-Null
            (@{ Name = $n; Goal = 'g'; Status = 'active'; Steps = @() } | ConvertTo-Json -Depth 6) |
                Set-Content -LiteralPath (Join-Path $legacyDir 'task.json') -Encoding UTF8

            (Import-GenAITask -Name $n -Root $R).Goal | Should -Be 'g'
            Add-GenAITaskAuditRecord -Name $n -Root $R -Record @{ time = 't'; event = 'created' }
            Test-Path -LiteralPath (Join-Path $legacyDir 'task-audit.jsonl') | Should -BeTrue
            @(Get-ChildItem -LiteralPath $R -Directory).Count | Should -Be 1
        }
    }
    It 'Save-GenAITask writes back into the legacy task directory' {
        InModuleScope PowerGenAI -Parameters @{ R = $script:root } {
            param($R)
            $n = 'caf' + [string][char]0xE9 + '-task'
            $legacyDir = Join-Path $R 'caf-task'
            New-Item -ItemType Directory -Path $legacyDir -Force | Out-Null
            (@{ Name = $n; Goal = 'g'; Status = 'active'; Steps = @() } | ConvertTo-Json -Depth 6) |
                Set-Content -LiteralPath (Join-Path $legacyDir 'task.json') -Encoding UTF8
            Save-GenAITask -Task @{ Name = $n; Goal = 'g2'; Status = 'active'; Steps = @() } -Root $R
            @(Get-ChildItem -LiteralPath $R -Directory).Count | Should -Be 1
            (Import-GenAITask -Name $n -Root $R).Goal | Should -Be 'g2'
        }
    }
    It 'still resolves a brand-new Unicode name to its own spelling when no legacy dir exists' {
        InModuleScope PowerGenAI -Parameters @{ R = $script:root } {
            param($R)
            $cyr = [string]::new([char[]]@(0x43F, 0x440, 0x43E, 0x435, 0x43A, 0x442))
            Save-GenAISession -Session @{ Name = $cyr; Messages = @() } -Root $R
            Test-Path -LiteralPath (Join-Path (Join-Path $R $cyr) 'session.json') | Should -BeTrue
            (Import-GenAISession -Name $cyr -Root $R).Name | Should -Be $cyr
        }
    }
}
