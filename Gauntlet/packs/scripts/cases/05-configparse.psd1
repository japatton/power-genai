@{
    # specs\05-configparse.md — the hardest spec in the pack: ten attempts against the development
    # model produced ten different failures and no pass. It combines TWO cycle detectors (include
    # and interpolation), three exactly-formatted diagnostic blocks keyed by the REFERRER, ordinal
    # ordering, and three exit codes. main.ini includes base.ini, which includes main.ini back.
    cases = @(
        @{
            name = 'includes-and-interpolation'
            fixture = @{
                'main.ini' = "; leading comment`n@include base.ini`n[app]`nname = myapp`nurl = http://`${app:host}:`${app:port}/x#frag`ndup = one`ndup = two`n[loop]`na = `${loop:b}`nb = `${loop:a}`n[missing]`nm = `${nope:key}"
                'base.ini' = "[app]`nhost = localhost`nport = 8080`nname = base-name`n@include main.ini"
            }
            parameters = @{ Path = '{fx}\main.ini' }
            assert = @(
                @{ type = 'exitCode'; value = 0 }
                @{ type = 'stdoutMatch'; pattern = '(?m)^\[app\]' }
                @{ type = 'stdoutMatch'; pattern = '(?m)^\[loop\]' }
                @{ type = 'stdoutMatch'; pattern = '(?m)^\[missing\]' }
                @{ type = 'stdoutMatch'; pattern = '(?m)^name = myapp$'
                   because = 'the later definition in main.ini overrides the one included from base.ini' }
                @{ type = 'stdoutMatch'; pattern = '(?m)^dup = two$'
                   because = 'the second definition of a key wins' }
                @{ type = 'stdoutMatch'; pattern = '(?m)^host = localhost$'
                   because = 'absence here means the @include was never processed' }
                @{ type = 'stdoutMatch'; pattern = '(?m)^port = 8080$' }
                @{ type = 'stdoutMatch'; pattern = '(?m)^url = http://localhost:8080/x#frag$'
                   because = 'both references resolve AND the # is kept: a # mid-value is not a comment' }
                @{ type = 'orderBefore'; first = '(?m)^dup = '; second = '(?m)^host = '
                   because = 'keys within a section are in ascending ordinal order' }
                @{ type = 'orderBefore'; first = '(?m)^host = '; second = '(?m)^url = ' }
                @{ type = 'stdoutMatch'; pattern = '(?m)^DUPLICATES$' }
                @{ type = 'stdoutMatch'; pattern = '(?m)^app:name\s+base\.ini:4\s+main\.ini:4\s*$'
                   because = 'file NAME only, with 1-based line numbers, in read order' }
                @{ type = 'stdoutMatch'; pattern = '(?m)^app:dup\s+main\.ini:6\s+main\.ini:7\s*$' }
                @{ type = 'stdoutMatch'; pattern = '(?m)^INCLUDE CYCLES$' }
                @{ type = 'stdoutMatch'; pattern = '(?m)^base\.ini -> main\.ini$'
                   because = 'the cycle is named referrer -> target, not target -> target' }
                @{ type = 'stdoutMatch'; pattern = '(?m)^UNRESOLVED$' }
                @{ type = 'stdoutMatch'; pattern = '(?m)^loop:a\s' }
                @{ type = 'stdoutMatch'; pattern = '(?m)^loop:b\s'
                   because = 'an interpolation cycle must be DETECTED and REPORTED, not merely survived' }
                @{ type = 'stdoutMatch'; pattern = '(?m)^missing:m\s+\$\{nope:key\}' }
                @{ type = 'stdoutNotMatch'; pattern = '(?m)^a = \s*$'
                   because = 'an unresolvable value keeps its ${...} text; it is not blanked' }
            )
        }
        @{
            name = 'missing-include'
            fixture = @{ 'main.ini' = "[a]`nk = v`n@include nothere.ini" }
            parameters = @{ Path = '{fx}\main.ini' }
            assert = @(
                @{ type = 'exitCode'; value = 5 }
                @{ type = 'stderrMatch'; pattern = '\S' }
                @{ type = 'stdoutMatch'; pattern = '(?m)^k = v$'
                   because = 'a missing include is reported and skipped; the run continues' }
            )
        }
        @{
            name = 'missing-file'
            fixture = @{ 'placeholder.txt' = 'x' }
            parameters = @{ Path = '{fx}\nope.ini' }
            assert = @( @{ type = 'exitCode'; value = 2 } )
        }
    )
}
