@{
    # specs\10-threeway.md - the hardest spec in the pack. Exit code is the ONLY signal a caller
    # gets about whether the merge was clean, so it is asserted in both directions.
    cases = @(
        @{
            name = 'clean-merge-one-side-changed'
            fixture = @{
                'base.txt'   = "alpha`nbeta`ngamma"
                'mine.txt'   = "alpha`nBETA-EDITED`ngamma"
                'theirs.txt' = "alpha`nbeta`ngamma"
            }
            parameters = @{
                BasePath   = '{fx}\base.txt'
                MinePath   = '{fx}\mine.txt'
                TheirsPath = '{fx}\theirs.txt'
                OutputPath = '{fx}\merged.txt'
            }
            assert = @(
                @{ type = 'exitCode'; value = 0
                   because = 'a region changed on only one side is not a conflict; exit 0 is the only clean signal a caller gets' }
                @{ type = 'fileExists'; path = 'merged.txt' }
                @{ type = 'fileMatch'; path = 'merged.txt'; pattern = '(?m)^BETA-EDITED$'
                   because = "the one side's change is taken" }
                @{ type = 'fileMatch'; path = 'merged.txt'; pattern = '(?m)^alpha$' }
                @{ type = 'fileMatch'; path = 'merged.txt'; pattern = '(?m)^gamma$' }
                @{ type = 'fileMatch'; path = 'merged.txt'; pattern = '\A(?!.*<<<<<<<)' 
                   because = 'no conflict markers in a clean merge' }
                @{ type = 'infoMatch'; pattern = '0 conflict' }
            )
        }
        @{
            name = 'both-sides-changed-differently'
            fixture = @{
                'base.txt'   = "alpha`nbeta`ngamma"
                'mine.txt'   = "alpha`nMINE`ngamma"
                'theirs.txt' = "alpha`nTHEIRS`ngamma"
            }
            parameters = @{
                BasePath   = '{fx}\base.txt'
                MinePath   = '{fx}\mine.txt'
                TheirsPath = '{fx}\theirs.txt'
                OutputPath = '{fx}\merged.txt'
            }
            assert = @(
                @{ type = 'exitCode'; value = 1
                   because = 'exit 1 on conflict is the only way a caller learns the merge needs attention' }
                @{ type = 'fileMatch'; path = 'merged.txt'; pattern = '<<<<<<< MINE' }
                @{ type = 'fileMatch'; path = 'merged.txt'; pattern = '(?m)^=======$' }
                @{ type = 'fileMatch'; path = 'merged.txt'; pattern = '>>>>>>> THEIRS' }
                @{ type = 'fileMatch'; path = 'merged.txt'; pattern = '(?m)^MINE$' }
                @{ type = 'fileMatch'; path = 'merged.txt'; pattern = '(?m)^THEIRS$' }
                @{ type = 'orderBefore'; first = '<<<<<<< MINE'; second = '(?m)^=======$'; stream = 'file'; path = 'merged.txt' }
                @{ type = 'orderBefore'; first = '(?m)^=======$'; second = '>>>>>>> THEIRS'; stream = 'file'; path = 'merged.txt' }
                @{ type = 'fileMatch'; path = 'merged.txt'; pattern = '(?m)^alpha$'
                   because = 'unchanged regions pass through once, not duplicated into the conflict' }
                @{ type = 'infoMatch'; pattern = '1 conflict' }
            )
        }
        @{
            name = 'same-edit-on-both-sides-is-not-a-conflict'
            fixture = @{
                'base.txt'   = "alpha`nbeta`ngamma"
                'mine.txt'   = "alpha`nSAME`ngamma"
                'theirs.txt' = "alpha`nSAME`ngamma"
            }
            parameters = @{
                BasePath   = '{fx}\base.txt'
                MinePath   = '{fx}\mine.txt'
                TheirsPath = '{fx}\theirs.txt'
                OutputPath = '{fx}\merged.txt'
            }
            assert = @(
                @{ type = 'exitCode'; value = 0
                   because = 'both sides made the SAME change, so the text is taken once and it is not a conflict' }
                @{ type = 'fileMatch'; path = 'merged.txt'; pattern = '(?m)^SAME$' }
                @{ type = 'fileMatch'; path = 'merged.txt'; pattern = '\A(?!.*<<<<<<<)' }
            )
        }
        @{
            name = 'missing-input'
            fixture = @{ 'base.txt' = "a" }
            parameters = @{
                BasePath   = '{fx}\base.txt'
                MinePath   = '{fx}\nope.txt'
                TheirsPath = '{fx}\base.txt'
            }
            assert = @( @{ type = 'exitCode'; value = 2 } )
        }
    )
}
