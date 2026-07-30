@{
    # specs\03-sessionize.md — the log is deliberately NOT in time order, 10.0.0.2's gap is
    # EXACTLY the 30-minute idle limit (inclusive, so it does NOT split), and 10.0.0.3 has a
    # single request (duration 0, which must still count as a session).
    cases = @(
        @{
            name = 'sessions-and-percentiles'
            fixture = @{
                'web.log' = "10.0.0.1 2026-03-01T10:00:00 GET /a 200`n10.0.0.2 2026-03-01T09:00:00 GET /b 200`nthis line is malformed`n10.0.0.1 2026-03-01T09:00:00 GET /c 200`n10.0.0.3 2026-03-01T11:00:00 GET /d 404`n10.0.0.1 2026-03-01T10:05:00 GET /e 200`n10.0.0.2 2026-03-01T09:30:00 GET /f 500`nanother bad one`n10.0.0.1 2026-03-01T09:20:00 GET /g 200"
            }
            parameters = @{ Path = '{fx}\web.log' }
            assert = @(
                @{ type = 'exitCode'; value = 0 }
                @{ type = 'stdoutMatch'; pattern = '(?m)^SESSIONS 4$'
                   because = '10.0.0.1 splits on a 40-minute gap; 10.0.0.2 does NOT split on an exactly-30-minute gap' }
                @{ type = 'stdoutMatch'; pattern = '(?m)^CLIENTS 3$' }
                @{ type = 'stdoutMatch'; pattern = '(?m)^SKIPPED 2$'
                   because = 'malformed lines are counted, not silently dropped' }
                @{ type = 'stdoutMatch'; pattern = '(?m)^DURATION P50 300$'
                   because = 'nearest-rank over (0,300,1200,1800): index ceil(0.5*4)=2 -> 300, not an interpolated 750' }
                @{ type = 'stdoutMatch'; pattern = '(?m)^DURATION P90 1800$' }
                @{ type = 'stdoutMatch'; pattern = '(?m)^DURATION P99 1800$' }
                @{ type = 'stdoutMatch'; pattern = '(?m)^TOP CLIENTS$' }
                @{ type = 'stdoutMatch'; pattern = '(?m)^10\.0\.0\.1 2 4$' }
                @{ type = 'stdoutMatch'; pattern = '(?m)^10\.0\.0\.2 1 2$' }
                @{ type = 'stdoutMatch'; pattern = '(?m)^10\.0\.0\.3 1 1$'
                   because = 'a single-request session has duration 0 and still counts' }
                @{ type = 'orderBefore'; first = '(?m)^10\.0\.0\.1 '; second = '(?m)^10\.0\.0\.2 '
                   because = 'ordered by request count descending' }
            )
        }
        @{
            name = 'no-parseable-lines'
            fixture = @{ 'web.log' = "garbage`nmore garbage" }
            parameters = @{ Path = '{fx}\web.log' }
            assert = @( @{ type = 'exitCode'; value = 3 } )
        }
        @{
            name = 'missing-file'
            fixture = @{ 'placeholder.txt' = 'x' }
            parameters = @{ Path = '{fx}\nope.log' }
            assert = @( @{ type = 'exitCode'; value = 2 } )
        }
    )
}
