BeforeAll {
    Import-Module (Join-Path $PSScriptRoot '_helpers\TestHelpers.psm1') -Force -Global
    Import-PowerGenAIForTest
}

Describe 'Get-GenAIApplyContext' {
    It 'includes @-referenced file contents and the repo tree' {
        InModuleScope PowerGenAI -Parameters @{ TD = $TestDrive } {
            param($TD)
            $work = Join-Path $TD 'w'
            New-Item -ItemType Directory -Path $work -Force | Out-Null
            [System.IO.File]::WriteAllText((Join-Path $work 'a.ps1'), 'Write-Host hi')
            [System.IO.File]::WriteAllText((Join-Path $work 'b.txt'), 'other')
            $ctx = Get-GenAIApplyContext -WorkingDir $work -Instruction 'tidy up @a.ps1 please'
            ($ctx.Files | ForEach-Object Path) | Should -Contain 'a.ps1'
            ($ctx.Files | Where-Object Path -eq 'a.ps1').Content | Should -Be 'Write-Host hi'
            ($ctx.TreePaths | Sort-Object) | Should -Be @('a.ps1', 'b.txt')
        }
    }
    It 'ignores a @-reference that does not exist' {
        InModuleScope PowerGenAI -Parameters @{ TD = $TestDrive } {
            param($TD)
            $work = Join-Path $TD 'w2'
            New-Item -ItemType Directory -Path $work -Force | Out-Null
            $ctx = Get-GenAIApplyContext -WorkingDir $work -Instruction 'create @new.ps1 from scratch'
            @($ctx.Files).Count | Should -Be 0
        }
    }
}

Describe 'Build-GenAIApplyMessages' {
    It 'builds system+user messages carrying the instruction and context' {
        InModuleScope PowerGenAI {
            $ctx = @{ TreePaths = @('a.ps1'); Files = @([pscustomobject]@{ Path = 'a.ps1'; Content = 'OLD' }) }
            $msgs = @(Build-GenAIApplyMessages -Instruction 'do the thing' -Context $ctx)
            $msgs.Count | Should -Be 2
            $msgs[0].role | Should -Be 'system'
            $msgs[0].content | Should -Match 'JSON'
            $msgs[1].content | Should -Match 'do the thing'
            $msgs[1].content | Should -Match 'OLD'
            $msgs[1].content | Should -Match 'a\.ps1'
        }
    }
}
