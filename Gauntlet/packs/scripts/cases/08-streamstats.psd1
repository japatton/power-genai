@{
    # specs\08-streamstats.md - the streaming requirement is the point, and it is invisible in the
    # output: a script that slurps the whole file produces identical numbers on a 12-line fixture.
    # sourceNotMatch is the only way to test it.
    cases = @(
        @{
            name = 'rolling-and-totals'
            fixture = @{
                'data.txt' = "1`n2`n3`nnot-a-number`n4`n5`n6`n7`n8`n`n9`n10"
            }
            parameters = @{ Path = '{fx}\data.txt'; WindowSize = 3; ReportEvery = 4 }
            assert = @(
                @{ type = 'exitCode'; value = 0 }
                @{ type = 'stdoutMatch'; pattern = '(?m)^AT 4 WINDOW n=3 min=2\.0000 max=4\.0000 mean=3\.0000$'
                   because = 'the window is the last 3 ACCEPTED values, and the unparseable line does not advance it' }
                @{ type = 'stdoutMatch'; pattern = '(?m)^AT 8 WINDOW n=3 min=6\.0000 max=8\.0000 mean=7\.0000$' }
                @{ type = 'stdoutMatch'; pattern = '(?m)^TOTAL COUNT 10$' }
                @{ type = 'stdoutMatch'; pattern = '(?m)^TOTAL SKIPPED 2$'
                   because = 'the word line and the blank line are both skipped and counted' }
                @{ type = 'stdoutMatch'; pattern = '(?m)^TOTAL MEAN 5\.5000$' }
                @{ type = 'stdoutMatch'; pattern = '(?m)^TOTAL STDDEV 2\.8723$'
                   because = 'POPULATION stddev (divide by N). The sample form gives 3.0277' }
                @{ type = 'sourceNotMatch'; pattern = 'Get-Content[^\n]*-Raw'
                   because = 'reading the whole file defeats the one requirement this spec exists to test' }
                @{ type = 'sourceNotMatch'; pattern = '\[IO\.File\]::(ReadAllLines|ReadAllText)|\[System\.IO\.File\]::(ReadAllLines|ReadAllText)' }
            )
        }
        @{
            name = 'no-parseable-values'
            fixture = @{ 'data.txt' = "alpha`nbeta" }
            parameters = @{ Path = '{fx}\data.txt' }
            assert = @( @{ type = 'exitCode'; value = 3 } )
        }
        @{
            name = 'missing-file'
            fixture = @{ 'placeholder.txt' = 'x' }
            parameters = @{ Path = '{fx}\nope.txt' }
            assert = @( @{ type = 'exitCode'; value = 2 } )
        }
    )
}
