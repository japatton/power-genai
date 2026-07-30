@{
    # specs\07-parallelhash.md - concurrency must not be observable in the output. Two files hold
    # IDENTICAL content so DISTINCT can catch a script that counts files instead of hashes, and the
    # expected hashes are of zero-filled files, which are byte-exact on every platform (text content
    # would differ by the trailing newline).
    cases = @(
        @{
            name = 'ordered-and-deduped'
            fixtureBytes = @{
                'a.txt'   = 10
                'b\c.txt' = 10    # same content as a.txt -> same hash
                'd.txt'   = 20
                'tiny.txt' = 1    # below MinimumBytes, skipped
            }
            parameters = @{ Path = '{fx}'; MinimumBytes = 2 }
            assert = @(
                @{ type = 'exitCode'; value = 0 }
                @{ type = 'stdoutMatch'; pattern = '(?m)^01d448afd928065458cf670b60f5a594d735af0172c8d67f22a81680132681ca  a\.txt$'
                   because = 'lowercase hash, TWO spaces, relative path' }
                @{ type = 'stdoutMatch'; pattern = '(?m)^01d448afd928065458cf670b60f5a594d735af0172c8d67f22a81680132681ca  b/c\.txt$'
                   because = 'identical content hashes identically, and the separator is / on every platform' }
                @{ type = 'stdoutMatch'; pattern = '(?m)^de47c9b27eb8d300dbb5f2c353e632c393262cf06340c4fa7f1b40c4cbd36f90  d\.txt$' }
                @{ type = 'orderBefore'; first = '(?m)^\w+  a\.txt$';   second = '(?m)^\w+  b/c\.txt$'
                   because = 'output is ordered by relative path, so completion order must not show through' }
                @{ type = 'orderBefore'; first = '(?m)^\w+  b/c\.txt$'; second = '(?m)^\w+  d\.txt$' }
                @{ type = 'stdoutMatch'; pattern = '(?m)^HASHED 3$' }
                @{ type = 'stdoutMatch'; pattern = '(?m)^SKIPPED 1$'
                   because = 'tiny.txt is below MinimumBytes and is counted, not ignored' }
                @{ type = 'stdoutMatch'; pattern = '(?m)^ERRORS 0$' }
                @{ type = 'stdoutMatch'; pattern = '(?m)^DISTINCT 2$'
                   because = 'three files, two distinct hashes - counting files here is the easy mistake' }
                @{ type = 'sourceMatch'; pattern = '(?s)ForEach-Object\s+(-\w+\s+\S+\s+)*-Parallel|Start-ThreadJob|ThreadJob'
                   because = 'the spec requires REAL PowerShell 7 parallelism; a sequential loop produces the same numbers on a fixture this small, so only the source shows whether the requirement was met' }
            )
        }
        @{
            name = 'missing-path'
            fixture = @{ 'placeholder.txt' = 'x' }
            parameters = @{ Path = '{fx}\nope' }
            assert = @( @{ type = 'exitCode'; value = 2 } )
        }
    )
}
