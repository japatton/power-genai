@{
    # Cases for specs\01-csvmerge.md. DATA ONLY - no scriptblocks, no code. Every check is a
    # declarative assertion evaluated by Test-GenAIGauntletAssertion.
    #
    # 'parameters' bind by NAME, which is fair here because the spec sheet dictates parameter names.
    # {fx} expands to the per-run fixture directory.
    cases = @(
        @{
            name = 'merge-union'
            # Three files with DIFFERENT columns: the union, its ordering, and blank-not-null filling
            # are the whole point of the spec.
            fixture = @{
                'in\a.csv' = "id,name`n1,alpha`n2,beta"
                'in\b.csv' = "id,city`n3,paris"
                'in\c.csv' = "name,id,zip`ngamma,4,75001"
            }
            parameters = @{
                Path       = '{fx}\in'
                OutputPath = '{fx}\merged.csv'
            }
            assert = @(
                @{ type = 'exitCode'; value = 0 }
                @{ type = 'stdoutNotMatch'; pattern = '\S'
                   because = 'the spec routes the summary to the Information stream and forbids echoing data to stdout' }
                @{ type = 'infoMatch'; pattern = 'Merged\s+3\s+file\(s\),\s+4\s+row\(s\)\s*->' }
                @{ type = 'fileExists'; path = 'merged.csv' }
                @{ type = 'csvColumns'; path = 'merged.csv'; columns = @('id','name','city','zip','SourceFile')
                   because = 'union by first appearance across files in name order, provenance column last' }

                @{ type = 'csvCell'; path = 'merged.csv'; row = 1; column = 'id';         value = '1' }
                @{ type = 'csvCell'; path = 'merged.csv'; row = 1; column = 'name';       value = 'alpha' }
                @{ type = 'csvCell'; path = 'merged.csv'; row = 1; column = 'city';       value = ''
                   because = 'a row from a file lacking a union column gets an empty string, not null and not the word null' }
                @{ type = 'csvCell'; path = 'merged.csv'; row = 1; column = 'SourceFile'; value = 'a.csv'
                   because = 'provenance is the file NAME only, never a full path' }

                @{ type = 'csvCell'; path = 'merged.csv'; row = 2; column = 'id';         value = '2' }
                @{ type = 'csvCell'; path = 'merged.csv'; row = 2; column = 'SourceFile'; value = 'a.csv' }

                @{ type = 'csvCell'; path = 'merged.csv'; row = 3; column = 'id';         value = '3' }
                @{ type = 'csvCell'; path = 'merged.csv'; row = 3; column = 'city';       value = 'paris' }
                @{ type = 'csvCell'; path = 'merged.csv'; row = 3; column = 'name';       value = '' }
                @{ type = 'csvCell'; path = 'merged.csv'; row = 3; column = 'SourceFile'; value = 'b.csv' }

                @{ type = 'csvCell'; path = 'merged.csv'; row = 4; column = 'id';         value = '4' }
                @{ type = 'csvCell'; path = 'merged.csv'; row = 4; column = 'name';       value = 'gamma' }
                @{ type = 'csvCell'; path = 'merged.csv'; row = 4; column = 'zip';        value = '75001' }
                @{ type = 'csvCell'; path = 'merged.csv'; row = 4; column = 'SourceFile'; value = 'c.csv'
                   because = 'files are processed in case-insensitive name order, and rows keep their in-file order' }
            )
        }

        @{
            name = 'refuse-overwrite'
            fixture = @{
                'in\a.csv'   = "id`n1"
                'merged.csv' = 'PRE-EXISTING'
            }
            parameters = @{
                Path       = '{fx}\in'
                OutputPath = '{fx}\merged.csv'
            }
            assert = @(
                @{ type = 'exitCode'; value = 4 }
                @{ type = 'stderrMatch'; pattern = '\S'
                   because = 'refusing silently gives a caller nothing to act on' }
                @{ type = 'fileMatch'; path = 'merged.csv'; pattern = '^PRE-EXISTING'
                   because = 'without -Force the existing file must be left exactly as it was' }
            )
        }

        @{
            name = 'missing-path'
            fixture = @{ 'placeholder.txt' = 'x' }
            parameters = @{
                Path       = '{fx}\nope'
                OutputPath = '{fx}\m.csv'
            }
            assert = @(
                @{ type = 'exitCode'; value = 2 }
                @{ type = 'stderrMatch'; pattern = '\S' }
                @{ type = 'fileAbsent'; path = 'm.csv' }
            )
        }

        @{
            name = 'no-csvs'
            fixture = @{ 'empty\readme.txt' = 'not a csv' }
            parameters = @{
                Path       = '{fx}\empty'
                OutputPath = '{fx}\m.csv'
            }
            assert = @(
                @{ type = 'exitCode'; value = 3 }
                @{ type = 'fileAbsent'; path = 'm.csv' }
            )
        }
    )
}
