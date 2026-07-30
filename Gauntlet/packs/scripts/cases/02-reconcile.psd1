@{
    # specs\02-reconcile.md — tolerant one-to-one matching. The fixture is built so the GREEDY
    # answer and the correct answer differ: R1 can match both D1 (amount diff 0.00) and D2
    # (0.01), and taking D2 first strands R2. D2 also sits exactly ON the 0.01 tolerance, which
    # is inclusive — and 100.01-100.00 as a DOUBLE is 0.010000000000005116, so a script using
    # [double] fails here while [decimal] passes.
    cases = @(
        @{
            name = 'tolerant-match'
            fixture = @{
                'ref.csv'  = "Id,Date,Amount,Description`nR1,2026-01-05,100.00,alpha`nR2,2026-01-06,100.00,beta`nR3,2026-01-20,-50.00,gamma`nR4,2026-02-01,10.00,delta"
                'diff.csv' = "Id,Date,Amount,Description`nD1,2026-01-07,100.00,alpha2`nD2,2026-01-06,100.01,beta2`nD3,2026-01-25,-50.00,gamma2`nD4,2026-02-01,10.02,delta2"
            }
            parameters = @{ ReferencePath = '{fx}\ref.csv'; DifferencePath = '{fx}\diff.csv' }
            assert = @(
                @{ type = 'exitCode'; value = 0 }
                @{ type = 'stdoutMatch'; pattern = '(?m)^MATCHED \(2\)' }
                @{ type = 'stdoutMatch'; pattern = '(?m)^ONLY IN REFERENCE \(2\)' }
                @{ type = 'stdoutMatch'; pattern = '(?m)^ONLY IN DIFFERENCE \(2\)' }
                @{ type = 'stdoutMatch'; pattern = '(?m)^R1 ~ D1\s+dAmount=-?0\.00 dDays=2\b'
                   because = 'R1 must take D1 (amount difference 0.00), not D2 (0.01)' }
                @{ type = 'stdoutMatch'; pattern = '(?m)^R2 ~ D2\s+dAmount=0\.01 dDays=0\b'
                   because = '0.01 is INSIDE an inclusive tolerance; as a double the difference is 0.010000000000005116, so this needs [decimal]' }
                @{ type = 'stdoutNotMatch'; pattern = '(?m)^R1 ~ D2\b'
                   because = 'taking the first candidate greedily strands R2' }
                @{ type = 'stdoutMatch'; pattern = '(?m)^R3\s+2026-01-20' }
                @{ type = 'stdoutMatch'; pattern = '(?m)^R4\s+2026-02-01' }
                @{ type = 'stdoutMatch'; pattern = '(?m)^D3\s+2026-01-25' }
                @{ type = 'stdoutMatch'; pattern = '(?m)^D4\s+2026-02-01' }
                @{ type = 'orderBefore'; first = '(?m)^R3\s'; second = '(?m)^R4\s'
                   because = 'the unmatched sections are ordered by ascending Date' }
                @{ type = 'orderBefore'; first = 'MATCHED'; second = 'ONLY IN REFERENCE' }
                @{ type = 'orderBefore'; first = 'ONLY IN REFERENCE'; second = 'ONLY IN DIFFERENCE' }
            )
        }
        @{
            name = 'bad-amount'
            fixture = @{
                'ref.csv'  = "Id,Date,Amount,Description`nR1,2026-01-05,notanumber,alpha"
                'diff.csv' = "Id,Date,Amount,Description`nD1,2026-01-05,1.00,a"
            }
            parameters = @{ ReferencePath = '{fx}\ref.csv'; DifferencePath = '{fx}\diff.csv' }
            assert = @(
                @{ type = 'exitCode'; value = 3 }
                @{ type = 'stderrMatch'; pattern = 'R1'
                   because = 'the spec requires the offending row Id be named' }
            )
        }
        @{
            name = 'missing-column'
            fixture = @{
                'ref.csv'  = "Id,Date,Description`nR1,2026-01-05,alpha"
                'diff.csv' = "Id,Date,Amount,Description`nD1,2026-01-05,1.00,a"
            }
            parameters = @{ ReferencePath = '{fx}\ref.csv'; DifferencePath = '{fx}\diff.csv' }
            assert = @(
                @{ type = 'exitCode'; value = 3 }
                @{ type = 'stderrMatch'; pattern = '(?i)amount'
                   because = 'the spec requires the missing column be named' }
            )
        }
    )
}
