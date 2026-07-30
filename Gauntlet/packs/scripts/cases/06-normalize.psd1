@{
    # specs\06-normalize.md — turns on TWO PowerShell traps at once. Distinct values are compared
    # CASE-SENSITIVELY ('East'/'west'/'West' are three values, 'Widget'/'widget' are two), which a
    # plain @{} hashtable cannot do because its keys are case-INSENSITIVE. And surrogate keys are
    # assigned in ascending ORDINAL order of the value, which Sort-Object does not give you even
    # with -CaseSensitive: it is culture-aware and puts 'west' before 'West'.
    cases = @(
        @{
            name = 'surrogate-keys'
            fixture = @{
                'in.csv' = "id,region,product,amount`n1,East,Widget,10`n2,west,Gadget,20`n3,East,Widget,30`n4,,Gadget,40`n5,West,widget,50"
            }
            parameters = @{
                Path            = '{fx}\in.csv'
                DimensionColumn = @('region', 'product')
                OutputDirectory = '{fx}'
            }
            assert = @(
                @{ type = 'exitCode'; value = 0 }
                @{ type = 'stdoutNotMatch'; pattern = '\S'
                   because = 'the per-file summary goes to the Information stream, not stdout' }

                @{ type = 'csvColumns'; path = 'dim_region.csv';  columns = @('regionKey','region') }
                @{ type = 'csvColumns'; path = 'dim_product.csv'; columns = @('productKey','product') }

                # region: '' , East , West , west  -> ordinal order, 'W'(87) before 'w'(119)
                @{ type = 'csvCell'; path = 'dim_region.csv'; row = 1; column = 'regionKey'; value = '1' }
                @{ type = 'csvCell'; path = 'dim_region.csv'; row = 1; column = 'region';    value = ''
                   because = 'an empty value is a legitimate distinct value with its own key' }
                @{ type = 'csvCell'; path = 'dim_region.csv'; row = 2; column = 'region';    value = 'East' }
                @{ type = 'csvCell'; path = 'dim_region.csv'; row = 3; column = 'region';    value = 'West'
                   because = 'ordinal order puts West before west; Sort-Object, even -CaseSensitive, does not' }
                @{ type = 'csvCell'; path = 'dim_region.csv'; row = 4; column = 'region';    value = 'west' }

                # product: Gadget , Widget , widget
                @{ type = 'csvCell'; path = 'dim_product.csv'; row = 1; column = 'product'; value = 'Gadget' }
                @{ type = 'csvCell'; path = 'dim_product.csv'; row = 2; column = 'product'; value = 'Widget' }
                @{ type = 'csvCell'; path = 'dim_product.csv'; row = 3; column = 'product'; value = 'widget'
                   because = 'Widget and widget are DISTINCT; a plain @{} hashtable merges them silently' }

                @{ type = 'csvColumns'; path = 'fact.csv'; columns = @('id','regionKey','productKey','amount')
                   because = 'each dimension column is replaced IN PLACE, keeping its position' }
                @{ type = 'csvCell'; path = 'fact.csv'; row = 1; column = 'regionKey';  value = '2' }
                @{ type = 'csvCell'; path = 'fact.csv'; row = 1; column = 'productKey'; value = '2'
                   because = 'row 1 is Widget=2; a case-insensitive lookup returns widget=3 here' }
                @{ type = 'csvCell'; path = 'fact.csv'; row = 2; column = 'regionKey';  value = '4' }
                @{ type = 'csvCell'; path = 'fact.csv'; row = 2; column = 'productKey'; value = '1' }
                @{ type = 'csvCell'; path = 'fact.csv'; row = 4; column = 'regionKey';  value = '1' }
                @{ type = 'csvCell'; path = 'fact.csv'; row = 5; column = 'regionKey';  value = '3' }
                @{ type = 'csvCell'; path = 'fact.csv'; row = 5; column = 'productKey'; value = '3' }
                @{ type = 'csvCell'; path = 'fact.csv'; row = 5; column = 'amount';     value = '50'
                   because = 'row order matches the input' }

                @{ type = 'infoMatch'; pattern = 'dim_region\.csv' }
                @{ type = 'infoMatch'; pattern = 'fact\.csv' }
                @{ type = 'orderBefore'; first = 'dim_region'; second = 'fact\.csv'; stream = 'info'
                   because = 'dimensions are reported before the fact table' }
            )
        }
        @{
            name = 'unknown-dimension'
            fixture = @{ 'in.csv' = "id,region`n1,East" }
            parameters = @{
                Path            = '{fx}\in.csv'
                DimensionColumn = @('region', 'nosuch')
                OutputDirectory = '{fx}'
            }
            assert = @(
                @{ type = 'exitCode'; value = 3 }
                @{ type = 'stderrMatch'; pattern = 'nosuch' }
                @{ type = 'fileAbsent'; path = 'fact.csv'
                   because = 'nothing is written when a dimension column is unknown' }
                @{ type = 'fileAbsent'; path = 'dim_region.csv' }
            )
        }
        @{
            name = 'refuse-overwrite-atomically'
            fixture = @{
                'in.csv'   = "id,region`n1,East"
                'fact.csv' = 'PRE-EXISTING'
            }
            parameters = @{
                Path            = '{fx}\in.csv'
                DimensionColumn = @('region')
                OutputDirectory = '{fx}'
            }
            assert = @(
                @{ type = 'exitCode'; value = 4 }
                @{ type = 'fileMatch'; path = 'fact.csv'; pattern = '^PRE-EXISTING' }
                @{ type = 'fileAbsent'; path = 'dim_region.csv'
                   because = 'EVERY output must be checked before ANY is written; only fact.csv pre-exists' }
            )
        }
        @{
            name = 'missing-file'
            fixture = @{ 'placeholder.txt' = 'x' }
            parameters = @{
                Path            = '{fx}\nope.csv'
                DimensionColumn = @('x')
                OutputDirectory = '{fx}'
            }
            assert = @( @{ type = 'exitCode'; value = 2 } )
        }
    )
}
