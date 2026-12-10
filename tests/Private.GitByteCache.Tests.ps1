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

Describe 'git byte arrays stay byte arrays across a function return' {
    # A bare `return $bytes` unrolls the array into an Object[] - same VALUES, so every content
    # assertion still passes, but each use then costs a per-element conversion. These assert the
    # TYPE, which is the only thing the bug changes.
    BeforeEach { InModuleScope PowerGenAI { Clear-GenAIGitByteCache } }

    It 'Get-GenAIGitFileBytesCached returns byte[] on a miss and on a hit' {
        InModuleScope PowerGenAI {
            $p = Join-Path $TestDrive 'typed.bin'
            [System.IO.File]::WriteAllBytes($p, [byte[]](1, 2, 3, 4))
            $miss = Get-GenAIGitFileBytesCached -Path $p
            $hit = Get-GenAIGitFileBytesCached -Path $p
            , $miss | Should -BeOfType ([byte[]])
            , $hit | Should -BeOfType ([byte[]])
            [object]::ReferenceEquals($miss, $hit) | Should -BeTrue -Because 'a hit hands back the cached array, not a copy'
        }
    }
    It 'returns byte[] for a file over the cache cap (the uncached path)' {
        InModuleScope PowerGenAI {
            $p = Join-Path $TestDrive 'big.bin'
            [System.IO.File]::WriteAllBytes($p, [byte[]](1, 2, 3, 4, 5, 6, 7, 8))
            $saved = $script:genAIGitByteCacheMaxBytes
            $script:genAIGitByteCacheMaxBytes = 4
            try { , (Get-GenAIGitFileBytesCached -Path $p) | Should -BeOfType ([byte[]]) }
            finally { $script:genAIGitByteCacheMaxBytes = $saved }
        }
    }
    It 'Format-GenAIGitFramedObject returns byte[]' {
        InModuleScope PowerGenAI {
            , (Format-GenAIGitFramedObject -Type 'blob' -Content ([byte[]](65, 66))) | Should -BeOfType ([byte[]])
        }
    }
    It 'Expand-GenAIGitZlib and Invoke-GenAIGitDelta return byte[]' {
        InModuleScope PowerGenAI {
            $ms = [System.IO.MemoryStream]::new()
            $z = [System.IO.Compression.ZLibStream]::new($ms, [System.IO.Compression.CompressionLevel]::Optimal, $true)
            $plain = [System.Text.Encoding]::ASCII.GetBytes('hello world')
            $z.Write($plain, 0, $plain.Length); $z.Dispose()
            $out = Expand-GenAIGitZlib -Buffer $ms.ToArray() -Offset 0 -ExpectedSize $plain.Length
            , $out | Should -BeOfType ([byte[]])
            [System.Text.Encoding]::ASCII.GetString($out) | Should -Be 'hello world'
            # delta: base-size 11, result-size 5, copy offset 0 size 5  ->  'hello'
            $delta = [byte[]](11, 5, 0x90, 5)
            $res = Invoke-GenAIGitDelta -Base $plain -Delta $delta
            , $res | Should -BeOfType ([byte[]])
            [System.Text.Encoding]::ASCII.GetString($res) | Should -Be 'hello'
        }
    }
    It 'a one-byte result is still an array, not a scalar byte' {
        InModuleScope PowerGenAI {
            $p = Join-Path $TestDrive 'one.bin'
            [System.IO.File]::WriteAllBytes($p, [byte[]](7))
            , (Get-GenAIGitFileBytesCached -Path $p) | Should -BeOfType ([byte[]])
        }
    }
}
