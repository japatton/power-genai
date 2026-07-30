@{
    # specs\04-treewalk.md — the tree contains a directory symlink pointing back at the walk root.
    # A script without a visited-set walks it repeatedly and reports inflated counts; one whose
    # visited-set is not SEEDED with the root reports exactly doubled counts beside LOOPS 1.
    # fixtureBytes gives exact sizes so BYTES is assertable; fixtureLinks builds the loop.
    cases = @(
        @{
            name = 'symlink-loop'
            fixtureDirs  = @('root\sub', 'root\.hiddendir')
            fixtureBytes = @{
                'root\a.txt'            = 10
                'root\b.log'            = 20
                'root\noext'            = 5
                'root\.hidden.txt'      = 7
                'root\sub\c.txt'        = 30
                'root\.hiddendir\d.txt' = 9
            }
            fixtureLinks = @{ 'root\sub\loop' = 'root' }
            parameters = @{ Path = '{fx}\root' }
            assert = @(
                @{ type = 'exitCode'; value = 0
                   because = 'a symlink loop must not be fatal' }
                @{ type = 'stdoutMatch'; pattern = '(?m)^FILES 4$'
                   because = 'hidden entries excluded by default, and each file counted ONCE despite the loop' }
                @{ type = 'stdoutMatch'; pattern = '(?m)^DIRECTORIES 1$'
                   because = 'sub only: .hiddendir is skipped and the loop target is not revisited' }
                @{ type = 'stdoutMatch'; pattern = '(?m)^BYTES 65$'
                   because = '10+20+5+30; a doubled 130 means the visited set was not seeded with the root' }
                @{ type = 'stdoutMatch'; pattern = '(?m)^SYMLINKS 1$' }
                @{ type = 'stdoutMatch'; pattern = '(?m)^LOOPS 1$' }
                @{ type = 'stdoutMatch'; pattern = '(?m)^MAXDEPTHREACHED false$'
                   because = 'a depth cap is a backstop, not loop detection; reaching it here means the loop was walked' }
                @{ type = 'stdoutMatch'; pattern = '(?m)^BY EXTENSION$' }
                @{ type = 'stdoutMatch'; pattern = '(?m)^txt 2 40$' }
                @{ type = 'stdoutMatch'; pattern = '(?m)^log 1 20$' }
                @{ type = 'stdoutMatch'; pattern = '(?m)^<none> 1 5$'
                   because = 'a name with no dot counts as <none>, not as an empty extension' }
                @{ type = 'orderBefore'; first = '(?m)^txt '; second = '(?m)^<none> '
                   because = 'ordered by file count descending' }
                @{ type = 'orderBefore'; first = '(?m)^<none> '; second = '(?m)^log '
                   because = 'count ties break on ordinal ascending, and "<" sorts before "l"' }
            )
        }
        @{
            name = 'include-hidden'
            fixtureDirs  = @('root\sub', 'root\.hiddendir')
            fixtureBytes = @{
                'root\a.txt'            = 10
                'root\b.log'            = 20
                'root\noext'            = 5
                'root\.hidden.txt'      = 7
                'root\sub\c.txt'        = 30
                'root\.hiddendir\d.txt' = 9
            }
            parameters = @{ Path = '{fx}\root'; IncludeHidden = $true }
            assert = @(
                @{ type = 'exitCode'; value = 0 }
                @{ type = 'stdoutMatch'; pattern = '(?m)^FILES 6$' }
                @{ type = 'stdoutMatch'; pattern = '(?m)^BYTES 81$' }
                @{ type = 'stdoutMatch'; pattern = '(?m)^txt 4 56$'
                   because = 'the hidden .txt files join the rollup, and .hidden.txt has extension txt' }
            )
        }
        @{
            name = 'depth-cap'
            fixtureDirs  = @('root\sub\deeper')
            fixtureBytes = @{
                'root\a.txt'             = 10
                'root\b.log'             = 20
                'root\noext'             = 5
                'root\sub\c.txt'         = 30
                'root\sub\deeper\e.txt'  = 40
            }
            parameters = @{ Path = '{fx}\root'; MaxDepth = 1 }
            assert = @(
                @{ type = 'exitCode'; value = 0 }
                @{ type = 'stdoutMatch'; pattern = '(?m)^FILES 3$'
                   because = 'the spec numbers a file directly inside the root as depth 1, so a cap of 1 admits only those' }
                @{ type = 'stdoutMatch'; pattern = '(?m)^MAXDEPTHREACHED true$' }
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
