BeforeAll {
    Import-Module (Join-Path $PSScriptRoot '_helpers\TestHelpers.psm1') -Force -Global
    Import-PowerGenAIForTest
}

Describe 'Get-GenAIGitFileBytesCached' {
    BeforeEach { InModuleScope PowerGenAI { Clear-GenAIGitByteCache } }

    It 'returns the file bytes' {
        InModuleScope PowerGenAI {
            $p = Join-Path $TestDrive 'a.bin'
            [System.IO.File]::WriteAllBytes($p, [byte[]](1, 2, 3, 4))
            ((Get-GenAIGitFileBytesCached -Path $p) -join ',') | Should -Be '1,2,3,4'
        }
    }

    It 'returns identical content on a second read and caches the path' {
        InModuleScope PowerGenAI {
            $p = Join-Path $TestDrive 'b.bin'
            [System.IO.File]::WriteAllBytes($p, [byte[]](9, 8, 7))
            $first = Get-GenAIGitFileBytesCached -Path $p
            $second = Get-GenAIGitFileBytesCached -Path $p
            ($second -join ',') | Should -Be ($first -join ',')
            $script:genAIGitByteCache.ContainsKey($p) | Should -BeTrue
        }
    }

    It 'invalidates when length changes' {
        InModuleScope PowerGenAI {
            $p = Join-Path $TestDrive 'c.bin'
            [System.IO.File]::WriteAllBytes($p, [byte[]](1, 1, 1))
            [void](Get-GenAIGitFileBytesCached -Path $p)
            [System.IO.File]::WriteAllBytes($p, [byte[]](2, 2, 2, 2))
            ((Get-GenAIGitFileBytesCached -Path $p) -join ',') | Should -Be '2,2,2,2'
        }
    }

    It 'invalidates when mtime changes at equal length' {
        InModuleScope PowerGenAI {
            $p = Join-Path $TestDrive 'm.bin'
            [System.IO.File]::WriteAllBytes($p, [byte[]](1, 1, 1))
            [void](Get-GenAIGitFileBytesCached -Path $p)
            [System.IO.File]::WriteAllBytes($p, [byte[]](5, 6, 7))   # same length, different bytes
            [System.IO.File]::SetLastWriteTimeUtc($p, ([datetime]'2030-01-01T00:00:00Z'))
            ((Get-GenAIGitFileBytesCached -Path $p) -join ',') | Should -Be '5,6,7'
        }
    }

    It 'returns but does not cache a file larger than the cap' {
        InModuleScope PowerGenAI {
            $saved = $script:genAIGitByteCacheMaxBytes
            try {
                $script:genAIGitByteCacheMaxBytes = 4
                $p = Join-Path $TestDrive 'big.bin'
                [System.IO.File]::WriteAllBytes($p, [byte[]](1, 2, 3, 4, 5, 6, 7, 8))
                (Get-GenAIGitFileBytesCached -Path $p).Length | Should -Be 8
                $script:genAIGitByteCache.ContainsKey($p) | Should -BeFalse
            } finally { $script:genAIGitByteCacheMaxBytes = $saved }
        }
    }

    It 'Clear-GenAIGitByteCache empties the cache' {
        InModuleScope PowerGenAI {
            $p = Join-Path $TestDrive 'd.bin'
            [System.IO.File]::WriteAllBytes($p, [byte[]](5, 5))
            [void](Get-GenAIGitFileBytesCached -Path $p)
            $script:genAIGitByteCache.Count | Should -BeGreaterThan 0
            Clear-GenAIGitByteCache
            $script:genAIGitByteCache.Count | Should -Be 0
        }
    }
}
