function Get-GenAIPowerShellTrap {
    <#
    .SYNOPSIS
        Statically detects PowerShell constructs that parse cleanly but behave wrongly at run time.
        Returns an array of warning strings; empty means nothing recognised.
    .DESCRIPTION
        Every rule here was found by running a model against spec sheets and watching what it
        produced - not invented from a style guide. Each one PARSES, so the existing syntax gate is
        blind to it, and each produced a plausible-looking script that did the wrong thing. That is
        the class worth catching: a crash announces itself, a wrong answer does not.

        These are WARNINGS, never refusals. Static detection cannot see enough context to be certain
        - a `[ref]` to a variable assigned `$null` is usually a bug but occasionally deliberate - and
        blocking a human's work on a heuristic is worse than telling them what to look at. The
        existing hard gates (parse errors, command and parameter resolution, PSScriptAnalyzer) keep
        their authority.

        Rules, with the failure each one actually produced:

          ref-null-init      `$d = $null` then `[datetime]::TryParseExact(...,[ref]$d)` throws
                             "Cannot find an overload ... argument count: 5" - PowerShell resolves
                             the overload from the ref variable's CURRENT type, and untyped $null
                             matches several.
          descending-range   `$a = $a[0..($a.Length - 2)]` is right for 2+ elements and WRONG for 1:
                             the range becomes 0..-1, which counts DOWN and yields indexes 0 and -1,
                             so a one-element array comes back with two copies and a stack you meant
                             to pop grows. A recursion guard built on it never unwinds and the script
                             hangs with no error at all.
          split-path-sets    `Split-Path -LiteralPath` cannot combine with -Leaf/-Parent/-Extension;
                             different parameter sets, and the failure appears only at run time.
          unknown-type       A type literal that does not resolve - e.g. LinkedHashSet, which is Java,
                             not .NET. Fails on the line that names it.
          param-shadow       A loop variable whose name matches a parameter ignoring case IS that
                             parameter: `foreach ($section in ...)` destroys `[string]$Section`, and a
                             later `if (-not $Section)` silently takes the wrong branch.
          stop-then-error    `$ErrorActionPreference = 'Stop'` plus a bare `Write-Error` before an
                             `exit <n>`: the Write-Error is itself terminating, so the script dies
                             there and the process returns 1 instead of the code you meant to set.
          console-write      `[Console]::Error/Out` bypasses the PowerShell streams, so redirection
                             and any harness capturing output see nothing.

        Pure: parses text, executes nothing.
    .PARAMETER Source
        The script or feature-body text to inspect.
    .EXAMPLE
        $warnings = Get-GenAIPowerShellTrap -Source $generated
    .NOTES
        PowerShell 7.6+. Private (not exported).
    #>
    [CmdletBinding()]
    param([Parameter(Mandatory = $true)][AllowEmptyString()][string]$Source)

    $found = [System.Collections.Generic.List[string]]::new()
    if ([string]::IsNullOrWhiteSpace($Source)) { return @() }

    $tokens = $null; $errors = $null
    $ast = [System.Management.Automation.Language.Parser]::ParseInput($Source, [ref]$tokens, [ref]$errors)
    # A body that does not parse is the syntax gate's business, not ours. Returning nothing here
    # keeps one failure from being reported twice in different words.
    if ($errors -and $errors.Count -gt 0) { return @() }
    if (-not $ast) { return @() }

    $find = {
        param($Type)
        $wanted = $Type   # read here so the nested predicate's use is visible to the analyzer
        @($ast.FindAll({ param($n) $n -is $wanted }, $true))
    }

    # ---- ref-null-init ------------------------------------------------------------------------
    # Variables assigned a bare $null, then handed to something as [ref].
    $nullAssigned = [System.Collections.Generic.HashSet[string]]::new([StringComparer]::OrdinalIgnoreCase)
    foreach ($a in (& $find ([System.Management.Automation.Language.AssignmentStatementAst]))) {
        if ($a.Left -is [System.Management.Automation.Language.VariableExpressionAst] -and
            $a.Right -is [System.Management.Automation.Language.CommandExpressionAst] -and
            $a.Right.Expression -is [System.Management.Automation.Language.VariableExpressionAst] -and
            $a.Right.Expression.VariablePath.UserPath -eq 'null') {
            [void]$nullAssigned.Add($a.Left.VariablePath.UserPath)
        }
    }
    if ($nullAssigned.Count -gt 0) {
        foreach ($c in (& $find ([System.Management.Automation.Language.ConvertExpressionAst]))) {
            if ($c.Type.TypeName.Name -ne 'ref') { continue }
            if ($c.Child -isnot [System.Management.Automation.Language.VariableExpressionAst]) { continue }
            $name = $c.Child.VariablePath.UserPath
            if ($nullAssigned.Contains($name)) {
                $found.Add("`$$name is assigned `$null and then passed as [ref]. .NET overload resolution uses the ref variable's CURRENT type, and untyped `$null matches several overloads - e.g. [datetime]::TryParseExact throws `"Cannot find an overload ... argument count`". Initialise it to its target type first (`[datetime]`$$name = [datetime]::MinValue`).")
            }
        }
    }

    # ---- descending-range ---------------------------------------------------------------------
    # 0..($x.Length - 2) / 0..($x.Count - 2): correct for 2+ elements, silently wrong for 1.
    # '..' is a BinaryExpressionAst with operator DotDot - there is no RangeExpressionAst.
    foreach ($r in (& $find ([System.Management.Automation.Language.BinaryExpressionAst]))) {
        if ($r.Operator -ne [System.Management.Automation.Language.TokenKind]::DotDot) { continue }
        $text = ($r.Extent.Text -replace '\s+', '')
        if ($text -match '^0\.\.\(?\$[\w:.]+\.(Length|Count)-2\)?$') {
            $found.Add("``$($r.Extent.Text)`` counts DOWN when the collection has one element: the range becomes 0..-1, which yields indexes 0 and -1 - the same element twice. A 'drop the last item' slice then GROWS a one-element array, and a stack built on it never unwinds. Use a [System.Collections.Generic.List[T]] with .RemoveAt(), or guard the count before slicing.")
        }
    }

    # ---- split-path-sets ----------------------------------------------------------------------
    foreach ($c in (& $find ([System.Management.Automation.Language.CommandAst]))) {
        if ($c.GetCommandName() -ne 'Split-Path') { continue }
        $params = @($c.CommandElements |
                    Where-Object { $_ -is [System.Management.Automation.Language.CommandParameterAst] } |
                    ForEach-Object { $_.ParameterName })
        $hasLiteral = @($params | Where-Object { 'LiteralPath'.StartsWith($_, [StringComparison]::OrdinalIgnoreCase) }).Count -gt 0
        $mode = @($params | Where-Object { $_ -imatch '^(Leaf|LeafBase|Parent|Extension|Qualifier|NoQualifier)$' })
        if ($hasLiteral -and $mode.Count -gt 0) {
            $found.Add("Split-Path -LiteralPath cannot be combined with -$($mode[0]): they are different parameter sets, and the call fails at run time with `"Parameter set cannot be resolved`". Use -Path instead.")
        }
    }

    # ---- unknown-type -------------------------------------------------------------------------
    # Type literals that do not resolve. Generic names are checked without their argument list,
    # since [List[string]] resolves only with the assembly-qualified arity in some contexts.
    $seenType = [System.Collections.Generic.HashSet[string]]::new([StringComparer]::OrdinalIgnoreCase)
    foreach ($t in (& $find ([System.Management.Automation.Language.TypeExpressionAst]))) {
        $name = $t.TypeName.FullName
        if (-not $name -or -not $seenType.Add($name)) { continue }
        $probe = $name -replace '\[.*$', ''
        if (($name -as [type]) -or ($probe -as [type])) { continue }
        # Common generics need their backtick arity to resolve by name alone; try that before
        # calling it unknown, so a legitimate [List[string]] is never reported.
        $generic = ($probe -replace '$', '`1')
        if ($generic -as [type]) { continue }
        $found.Add("The type [$name] does not resolve. A name that looks plausible but does not exist (LinkedHashSet is Java, not .NET) fails on the line that mentions it. For ordered uniqueness use [ordered]@{}; otherwise build from HashSet[T], List[T], Dictionary[K,V].")
    }

    # ---- param-shadow -------------------------------------------------------------------------
    # PowerShell variable names are case-INSENSITIVE, so a loop variable overwrites a parameter of
    # the same name and the caller's value is silently gone.
    $paramNames = [System.Collections.Generic.HashSet[string]]::new([StringComparer]::OrdinalIgnoreCase)
    foreach ($pb in (& $find ([System.Management.Automation.Language.ParamBlockAst]))) {
        foreach ($p in $pb.Parameters) { [void]$paramNames.Add($p.Name.VariablePath.UserPath) }
    }
    if ($paramNames.Count -gt 0) {
        foreach ($f in (& $find ([System.Management.Automation.Language.ForEachStatementAst]))) {
            $v = $f.Variable.VariablePath.UserPath
            if ($paramNames.Contains($v)) {
                $found.Add("The loop variable `$$v has the same name as a parameter, ignoring case - in PowerShell that IS the same variable. After the loop the parameter holds the last item iterated, and a later test like `"if (-not `$$v)`" silently takes the wrong branch. Rename the loop variable (`$${v}Item`).")
            }
        }
    }

    # ---- stop-then-error ----------------------------------------------------------------------
    # $ErrorActionPreference='Stop' makes a bare Write-Error terminating, so an intended exit code
    # is never reached and the process returns 1.
    $setsStop = $false
    foreach ($a in (& $find ([System.Management.Automation.Language.AssignmentStatementAst]))) {
        if ($a.Left -is [System.Management.Automation.Language.VariableExpressionAst] -and
            $a.Left.VariablePath.UserPath -ieq 'ErrorActionPreference' -and
            $a.Right.Extent.Text -imatch "'Stop'|`"Stop`"") { $setsStop = $true }
    }
    if ($setsStop -and (& $find ([System.Management.Automation.Language.ExitStatementAst])).Count -gt 0) {
        foreach ($c in (& $find ([System.Management.Automation.Language.CommandAst]))) {
            if ($c.GetCommandName() -ne 'Write-Error') { continue }
            $names = @($c.CommandElements |
                       Where-Object { $_ -is [System.Management.Automation.Language.CommandParameterAst] } |
                       ForEach-Object { $_.ParameterName })
            if (@($names | Where-Object { 'ErrorAction'.StartsWith($_, [StringComparison]::OrdinalIgnoreCase) }).Count -eq 0) {
                $found.Add("With `$ErrorActionPreference = 'Stop', a bare Write-Error is itself TERMINATING: the script dies on that line and the process exits 1, never reaching the exit code you set. Add -ErrorAction Continue to the diagnostic, then exit.")
                break
            }
        }
    }

    # ---- console-write ------------------------------------------------------------------------
    if ($Source -match '\[Console\]::(Error|Out)\s*\.\s*Write') {
        $found.Add("[Console]::Error/Out bypasses the PowerShell streams, so redirection (2>, 6>) and any harness capturing output see nothing. Use Write-Error / Write-Output / Write-Information.")
    }

    return @($found)
}
