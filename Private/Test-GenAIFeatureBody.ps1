function Test-GenAIFeatureBody {
    <#
    .SYNOPSIS
        Parses a /buildfeature model response, assembles the full feature file, and validates it.
    .DESCRIPTION
        Pure helper for New-GenAIFeature. Extracts the COMMAND/DESCRIPTION and the longest fenced
        code block from the model's text, assembles the global: function + Register call exactly as
        it will be written to disk, and validates it with the PowerShell AST (no external URLs,
        correct Invoke-GenAIRestCall params, no @args, no re-declared scaffold), plus a
        PSScriptAnalyzer pass over the assembled file that turns Error-severity findings (e.g.
        PSAvoidAssignmentToAutomaticVariable - `$host = ...`) into issues too - see
        Get-GenAIScriptAnalyzerIssues for why that check is Error-only and always optional -
        returning issues (hard, trigger a retry) and warnings (soft, shown as NOTE). No I/O, no
        gateway calls, and no code execution (PSScriptAnalyzer parses; it never runs anything).
        Also (fix 4 of the buildfeature-guardrails work, from a 33-generation ollama battery): a
        contract-metadata leak (COMMAND:/DESCRIPTION:/COMMANDTYPE:/TESTHINT: echoed back as the
        feature's own output) is a hard ISSUE when wrapped in a statement (e.g. Write-Host "COMMAND:
        ...") since silently deleting it could leave nonsensical code, but silently STRIPPED when
        it is a bare drifted line (harmless, and stripping is the correct repair). Also (fix 5): a
        Usage: line naming a different slash-command than the one actually registered is a
        WARNING (a body can be fully working under its real name, so this must not fail
        generation - ExistingCommands is consulted so a Usage: line that legitimately references
        another real command is not flagged). Also (fix 6): an unrequested-looking gateway call
        (Invoke-GenAIRestCall/-StreamCall in an Action-type body) or a destructive cmdlet
        (Remove-Item, Remove-ItemProperty, Clear-Content, Clear-Item) with no confirmation
        anywhere are both WARNINGS - the user may genuinely want either, so /buildfeature's human
        confirm-before-save gate stays the enforcement point; this function's job is only to make
        sure that human has something to notice.
    .PARAMETER AiText
        The raw model response text.
    .PARAMETER FeatureName
        The human-supplied function name (used for the command fallback and the wrapper).
    .PARAMETER Description
        The original feature request (used as a description/help fallback).
    .PARAMETER ExistingCommands
        The currently-registered slash-command names, used to compute WillOverwrite and (as a
        legitimate-mention escape hatch) to avoid flagging a Usage: line that names another real
        command on purpose.
    .OUTPUTS
        [pscustomobject] with Command, Description, DescEscaped, CommandType, TestHint, FullCode,
        Issues, Warnings, WillOverwrite.
    .NOTES
        PowerShell 7.6+. Private (not exported).
    #>
    [CmdletBinding()]
    param(
        [string]$AiText,
        [string]$FeatureName,
        [string]$Description,
        [string[]]$ExistingCommands = @()
    )

    # --- Format auto-detect: JSON envelope (bare or fenced) takes precedence over fence mode ---
    $envelope = $null
    $trimmedText = ([string]$AiText).Trim()
    if ($trimmedText.StartsWith('{')) {
        try {
            $cand = $trimmedText | ConvertFrom-Json
            if ($cand -and $cand.PSObject.Properties['body']) { $envelope = $cand }
        } catch { Write-Verbose 'AiText is not bare JSON; trying fenced JSON.' }
    }
    if (-not $envelope) {
        foreach ($fb in [regex]::Matches($AiText, '(?s)```[^\n]*\n(.*?)```')) {
            $inner = $fb.Groups[1].Value.Trim()
            if ($inner.StartsWith('{')) {
                try {
                    $cand = $inner | ConvertFrom-Json
                    if ($cand -and $cand.PSObject.Properties['body']) { $envelope = $cand; break }
                } catch { Write-Verbose 'Fenced block is not envelope JSON.' }
            }
        }
    }

    # --- Extract COMMAND (with fallback derived from the function name) ---
    $command = ''
    if ($envelope -and $envelope.command) { $command = [string]$envelope.command }
    else {
        $mC = [regex]::Match($AiText, '(?m)^\s*COMMAND:\s*(\S+)')
        if ($mC.Success) { $command = $mC.Groups[1].Value }
    }
    $command = ($command -replace '[^a-zA-Z0-9]', '').ToLower()
    if ([string]::IsNullOrWhiteSpace($command)) {
        $command = (($FeatureName -replace '^(?i)(Invoke|Get|Set|New|Add|Remove|Start|Stop)-', '') -replace '[^a-zA-Z0-9]', '').ToLower()
    }
    if ([string]::IsNullOrWhiteSpace($command)) { $command = 'newfeature' }

    $coreReserved = @('help', 'exit', 'quit', 'clear', 'reload', 'buildfeature')
    if ($coreReserved -contains $command) { $command = $command + 'cmd' }

    $willOverwrite = $false
    if ($ExistingCommands -contains $command) { $willOverwrite = $true }

    # --- Extract DESCRIPTION (fallback to the user's request, trimmed) ---
    $desc = ''
    if ($envelope -and $envelope.description) { $desc = [string]$envelope.description }
    else {
        $mD = [regex]::Match($AiText, '(?m)^\s*DESCRIPTION:\s*(.+)$')
        if ($mD.Success) { $desc = $mD.Groups[1].Value.Trim() }
    }
    if ([string]::IsNullOrWhiteSpace($desc)) {
        $desc = $Description
        if ($desc.Length -gt 80) { $desc = $desc.Substring(0, 80) }
    }
    $descEscaped = $desc.Replace("'", "''")

    # --- commandType (Action default) and optional testHint, from envelope or fence-mode lines ---
    $commandType = 'Action'
    $testHint = ''
    if ($envelope) {
        if ($envelope.PSObject.Properties['commandType'] -and ([string]$envelope.commandType) -match '^(?i)prompt$') { $commandType = 'Prompt' }
        if ($envelope.PSObject.Properties['testHint']) { $testHint = [string]$envelope.testHint }
    } else {
        $mT = [regex]::Match($AiText, '(?m)^\s*COMMANDTYPE:\s*(\S+)')
        if ($mT.Success -and $mT.Groups[1].Value -match '^(?i)prompt$') { $commandType = 'Prompt' }
        $mH = [regex]::Match($AiText, '(?m)^\s*TESTHINT:\s*(.+)$')
        if ($mH.Success) { $testHint = $mH.Groups[1].Value.Trim() }
    }

    # --- Extract the body: take the LONGEST fenced block (robust against prose) ---
    $rawBody = ''
    if ($envelope) {
        $rawBody = [string]$envelope.body
    } else {
        $blocks = [regex]::Matches($AiText, '(?s)```[^\n]*\n(.*?)```')
        if ($blocks.Count -gt 0) {
            $best = $blocks[0]
            foreach ($m in $blocks) {
                if ($m.Groups[1].Value.Length -gt $best.Groups[1].Value.Length) { $best = $m }
            }
            $rawBody = $best.Groups[1].Value
        }
    }
    $rawBody = ($rawBody -replace "`r`n", "`n").Trim()
    # If the model echoed a BARE COMMAND:/DESCRIPTION:/COMMANDTYPE:/TESTHINT: line inside the
    # block, drop it silently: a bare header line is pure drift (a duplicated label that adds
    # nothing), and stripping it is exactly the right repair - the rest of the block is still a
    # real body. This must cover all four contract fields, not just the two original ones: a
    # generation that echoed only COMMANDTYPE:/TESTHINT: would otherwise sail through untouched.
    #
    # TOKENIZER-AWARE, not a blind regex. A `(?im)^...` replace also matches inside string
    # literals, so a feature whose here-string legitimately contains a usage banner line like
    # "Command: showhelp" had that line SILENTLY DELETED - the body still parsed, so no issue and
    # no warning was raised and the feature shipped printing the wrong text. Contract drift only
    # ever appears as a bare line at the STATEMENT level, so tokenizing and skipping any line that
    # falls inside a string/here-string token strips exactly what it should and nothing else.
    $rawBody = Remove-GenAIContractPreamble -Body $rawBody

    $issues   = @()
    $warnings = @()

    # Run-time traps that PARSE cleanly, so the syntax gate and command resolution are both blind
    # to them. Warnings, never issues: each is a heuristic, and blocking a human on a heuristic is
    # worse than telling them what to look at. Every rule was found by watching a model actually
    # produce it - see Get-GenAIPowerShellTrap.
    foreach ($trap in @(Get-GenAIPowerShellTrap -Source $rawBody)) { $warnings += $trap }

    if ([string]::IsNullOrWhiteSpace($rawBody)) {
        $issues += "No code body found. Return the body inside a single ```powershell block (or the 'body' field of the JSON envelope)."
    }

    # Contract metadata that survives the bare-line strip above is a different, worse failure:
    # the model WRAPPED the field in a statement instead of writing it bare - e.g.
    #   Write-Host "COMMAND: showtime" -NoNewline
    # (verbatim from the F01-R2 battery fixture, all four fields, one per Write-Host line). That
    # line doesn't start with "COMMAND:" so the line-start strip above never touches it, and the
    # generated /utcnow command's entire runtime behaviour was printing protocol metadata at the
    # user - zero issues, validation passed. Silently deleting the string here would be WRONG in
    # the other direction: the surrounding Write-Host call (or whatever statement wraps it) is the
    # model's actual attempt at the feature, and removing just the literal could leave dead code,
    # a syntax error, or a call with no purpose left. So this is a hard ISSUE instead of a strip -
    # it sends the generation back through the retry loop so the model writes real behaviour.
    # Case-SENSITIVE on purpose: the contract instructs the model to emit these fields in exact
    # upper case, and real leaks reproduce that case verbatim, so matching only the exact tokens
    # keeps this from firing on ordinary text that happens to contain the word "command".
    if ($rawBody -cmatch '(?<![A-Za-z])(COMMANDTYPE|COMMAND|DESCRIPTION|TESTHINT)\s*:') {
        $issues += "The body still echoes contract metadata (COMMAND:/DESCRIPTION:/COMMANDTYPE:/TESTHINT:) as output instead of doing real work. Remove the echoed field(s) and write the feature's actual behavior."
    }

    # Anti-drift: the model must NOT re-emit the scaffold the tool already owns.
    if ($rawBody -match '(?im)^\s*function\b')            { $issues += "Do not declare a function. Write only the statements that go inside it." }
    if ($rawBody -match '(?i)Register-GenAISlashCommand') { $issues += "Do not call Register-GenAISlashCommand. The CLI registers the command for you." }
    if ($rawBody -match '(?i)\[CmdletBinding\(\)\]')      { $issues += "Do not include [CmdletBinding()] or a param() block. Use the provided `$CommandInput." }

    # Assemble the full file so we validate exactly what gets written to disk.
    # The body is inserted WITHOUT re-indentation: indenting would push a here-string's
    # closing "@ off column 0 and break any here-string the feature uses.
    $bodyForFile = $rawBody -replace "`n", "`r`n"

    # Comment-based help baked into the generated feature so it is self-documenting too.
    # Collapse whitespace and neutralize any "#>" so model/user text can't close the block early.
    $descForHelp    = (($desc -replace '\s+', ' ') -replace '#>', '# >').Trim()
    $requestForHelp = (($Description -replace '\s+', ' ') -replace '#>', '# >').Trim()
    $genDate        = (Get-Date -Format 'yyyy-MM-dd')

    $fullCode = @"
function global:$FeatureName {
    <#
    .SYNOPSIS
        $descForHelp
    .DESCRIPTION
        Auto-generated PowerGenAI feature, registered as the /$command slash command.
        Original request: $requestForHelp
    .PARAMETER CommandInput
        The argument string passed after /$command (may be empty).
    .EXAMPLE
        /$command
    .NOTES
        Generated by /buildfeature on $genDate. PowerShell 7.6+.
    #>
    [CmdletBinding()]
    param([string]`$CommandInput)

$bodyForFile
}

Register-GenAISlashCommand -Name '$command' -Description '$descEscaped' -Type '$commandType' -Action {
    param(`$CommandInput)
    global:$FeatureName -CommandInput `$CommandInput
}
"@

    # --- AST validation (keep the AST; don't regex the source) ---
    $tokens = $null
    $parseErrors = $null
    $ast = [System.Management.Automation.Language.Parser]::ParseInput($fullCode, [ref]$tokens, [ref]$parseErrors)

    if ($parseErrors -and $parseErrors.Count -gt 0) {
        foreach ($pe in $parseErrors) { $issues += ("Syntax error: " + $pe.Message) }
    }

    if ($ast) {
        # No external endpoints (check string literals, so comments don't trip it).
        $strNodes = $ast.FindAll({ param($n)
            $n -is [System.Management.Automation.Language.StringConstantExpressionAst] -or
            $n -is [System.Management.Automation.Language.ExpandableStringExpressionAst]
        }, $true)
        foreach ($s in $strNodes) {
            if ($s.Extent.Text -match '(?i)googleapis\.com' -or $s.Extent.Text -match '(?i)api\.openai\.com') {
                $issues += "Do not call external APIs. Use the internal gateway: Invoke-GenAIRestCall."
                break
            }
        }

        # Destructive cmdlets: kept deliberately SHORT and specific to operations that
        # irreversibly destroy EXISTING user data with no OS-level undo (no recycle bin in
        # PowerShell) - Remove-Item/Remove-ItemProperty delete files, directories, and registry
        # values outright; Clear-Content/Clear-Item wipe an item's contents/value in place. A
        # real battery generation (F17-R1, asked for a "/delete files" feature) produced
        # `Get-ChildItem -Recurse | Remove-Item -Force` with no confirmation anywhere and passed
        # validation with zero issues and zero warnings. Deliberately NOT a giant blocklist (e.g.
        # no Stop-Process, Set-Content, Rename-Item): a warning that fires on every ordinary
        # file-writing feature gets ignored, which defeats the point of putting it in front of the
        # human reviewer at all.
        $destructiveCmdlets = @('Remove-Item', 'Remove-ItemProperty', 'Clear-Content', 'Clear-Item')
        $flaggedGatewayCall = $false
        $flaggedDestructive = @{}

        # Inspect calls: Invoke-GenAIRestCall may only use -Endpoint/-Method/-Body; flag @args; warn on ConvertTo-Json.
        $cmdNodes = $ast.FindAll({ param($n) $n -is [System.Management.Automation.Language.CommandAst] }, $true)
        foreach ($c in $cmdNodes) {
            $cn = $c.GetCommandName()
            if ($cn -and $cn -ieq 'Invoke-GenAIRestCall') {
                foreach ($el in $c.CommandElements) {
                    if ($el -is [System.Management.Automation.Language.CommandParameterAst]) {
                        if ($el.ParameterName -notin @('Endpoint', 'Method', 'Body')) {
                            # Deliberately an ALLOWLIST, not a reflection of the function's real
                            # signature: -TimeoutSec exists but is reserved for the internal
                            # distillation path, so generated features may not reach for it.
                            $issues += ("Invoke-GenAIRestCall may not be called with -" + $el.ParameterName + " here. Use only -Endpoint, -Method, -Body (a hashtable).")
                        }
                    }
                }
            }
            if ($cn -and $cn -ieq 'ConvertTo-Json') {
                $warnings += "Uses ConvertTo-Json — confirm it is not double-serializing the gateway body."
            }

            # Unrequested gateway call: a real battery generation reproduced /buildfeature's own
            # few-shot example VERBATIM (Invoke-GenAIRestCall to chat/completions) inside a feature
            # that was asked to validate an IPv4 address LOCALLY - i.e. a "local" feature silently
            # sends the user's input to the model provider. That is a data-egress decision the
            # human reviewing the diff should consciously notice, not something a pure validator
            # can decide is wrong (the user may have genuinely asked for an AI-backed feature - the
            # F06-R2 fixture calling the gateway is a perfectly fine, working generation). So this
            # is a WARNING (shown on the review screen), never an issue: it must not block a
            # feature that legitimately needs the AI, only make the gateway call visible before
            # save. Scoped to CommandType 'Action' - a 'Prompt' body calling the gateway itself is
            # already caught, with a more specific double-call message, by the check above.
            if ($cn -and ($cn -ieq 'Invoke-GenAIRestCall' -or $cn -ieq 'Invoke-GenAIStreamCall') -and
                $commandType -eq 'Action' -and -not $flaggedGatewayCall) {
                $flaggedGatewayCall = $true
                $warnings += "Calls the AI gateway ($cn) — this sends data to the model provider. Confirm this feature was actually asked to call the AI; an unrequested gateway call is a data-egress risk."
            }

            if ($cn -and ($destructiveCmdlets -contains $cn) -and -not $flaggedDestructive.ContainsKey($cn)) {
                $flaggedDestructive[$cn] = $true
                $warnings += "Calls $cn — a destructive operation with no confirmation prompt anywhere in the body. Review carefully what this deletes before saving."
            }
        }

        # --- Command resolution + parameter validation (static; catches "saved but broken") ---
        $flaggedCommands = @{}
        foreach ($c in $cmdNodes) {
            $cn = $c.GetCommandName()
            if (-not $cn) { continue }                                   # & $var - not statically resolvable
            $cnBare = $cn -replace '^global:', ''
            if ($cnBare -ieq $FeatureName) { continue }                  # self-reference (global: or bare)
            if ($cn -ieq 'Invoke-GenAIRestCall') { continue }            # dedicated check above owns this

            # Get-Command's -Name is a WILDCARD pattern, and -ErrorAction SilentlyContinue does
            # NOT suppress a WildcardPatternException: it is thrown while compiling the pattern
            # during parameter binding, before the cmdlet's own non-terminating-error machinery
            # ever runs, so the common parameter has no effect on it. A generated command name
            # containing '[', ']', '*', or '?' (e.g. a model emitting 'foo[bar') reproduces this -
            # Get-Command -Name 'foo[bar' -ErrorAction SilentlyContinue throws instead of returning
            # $null. Semantically we want "does a command with exactly this name exist", not a
            # wildcard search, so escape first (a no-op for an ordinary name); the try/catch is
            # belt-and-braces against any OTHER unanticipated Get-Command failure, because this is
            # a pure validator that must never crash - a bad token must become a clean issue that
            # feeds the /buildfeature retry loop, never an unhandled exception. Do not "simplify"
            # this back to a bare call.
            $cnEscaped = [System.Management.Automation.WildcardPattern]::Escape($cn)
            try {
                $ri = Get-Command -Name $cnEscaped -ErrorAction SilentlyContinue
            } catch {
                $ri = $null
            }
            if (-not $ri) {
                if (-not $flaggedCommands.ContainsKey($cn)) {
                    $flaggedCommands[$cn] = $true
                    $issues += ("Unknown command '" + $cn + "' - it is not available in PowerShell 7 on this system. Use a command that exists.")
                }
                continue
            }

            # Parameter-name validation for cmdlets/functions (skip Applications/scripts).
            $resolved = $ri
            if ($ri.CommandType -eq 'Alias' -and $ri.ResolvedCommand) { $resolved = $ri.ResolvedCommand }
            if ($resolved.CommandType -notin @('Cmdlet', 'Function')) { continue }
            if (-not $resolved.Parameters -or $resolved.Parameters.Count -eq 0) { continue }

            $paramNames = @($resolved.Parameters.Keys)
            foreach ($pv in $resolved.Parameters.Values) { $paramNames += @($pv.Aliases) }

            foreach ($el in $c.CommandElements) {
                if ($el -isnot [System.Management.Automation.Language.CommandParameterAst]) { continue }
                $pn = $el.ParameterName
                $exact  = @($paramNames | Where-Object { $_ -ieq $pn })
                $prefix = @($paramNames | Where-Object { $_.StartsWith($pn, [System.StringComparison]::OrdinalIgnoreCase) })
                if ($exact.Count -eq 0 -and $prefix.Count -ne 1) {
                    $dupKey = $cn + ' -' + $pn
                    if (-not $flaggedCommands.ContainsKey($dupKey)) {
                        $flaggedCommands[$dupKey] = $true
                        $issues += ("'" + $cn + "' has no parameter -" + $pn + " (or it is ambiguous). Check the command's real parameters.")
                    }
                }
            }
        }

        $varNodes = $ast.FindAll({ param($n) $n -is [System.Management.Automation.Language.VariableExpressionAst] }, $true)
        foreach ($v in $varNodes) {
            if ($v.Splatted -and $v.VariablePath.UserPath -ieq 'args') {
                $issues += "Do not use @args. The body receives `$CommandInput."
                break
            }
        }

        # HARD GATE: any variable READ but never ASSIGNED in the body is a broken feature
        # (the model invents $path/$FilePath instead of mapping $CommandInput). Collect every
        # assignment target, then flag reads with no assignment anywhere in the body.
        $assigned = [System.Collections.Generic.HashSet[string]]::new([System.StringComparer]::OrdinalIgnoreCase)
        [void]$assigned.Add('CommandInput')
        $autoVars = @('_', 'PSItem', 'true', 'false', 'null', 'args', 'input', 'this', 'Matches',
            'Error', 'LASTEXITCODE', 'PSScriptRoot', 'PSCommandPath', 'PWD', 'HOME', 'Host',
            'PROFILE', 'PSVersionTable', 'ErrorActionPreference', 'VerbosePreference',
            'ProgressPreference', 'WarningPreference', 'InformationPreference', 'PSBoundParameters', 'PSCmdlet')
        foreach ($a in $autoVars) { [void]$assigned.Add($a) }

        $assignNodes = $ast.FindAll({ param($n) $n -is [System.Management.Automation.Language.AssignmentStatementAst] }, $true)
        foreach ($an in $assignNodes) {
            foreach ($lhsVar in $an.Left.FindAll({ param($n) $n -is [System.Management.Automation.Language.VariableExpressionAst] }, $true)) {
                [void]$assigned.Add($lhsVar.VariablePath.UserPath)
            }
        }
        foreach ($fe in $ast.FindAll({ param($n) $n -is [System.Management.Automation.Language.ForEachStatementAst] }, $true)) {
            if ($fe.Variable) { [void]$assigned.Add($fe.Variable.VariablePath.UserPath) }
        }
        foreach ($pd in $ast.FindAll({ param($n) $n -is [System.Management.Automation.Language.ParameterAst] }, $true)) {
            [void]$assigned.Add($pd.Name.VariablePath.UserPath)
        }
        foreach ($fl in $ast.FindAll({ param($n) $n -is [System.Management.Automation.Language.ForStatementAst] }, $true)) {
            if ($fl.Initializer) {
                foreach ($iv in $fl.Initializer.FindAll({ param($n) $n -is [System.Management.Automation.Language.VariableExpressionAst] }, $true)) {
                    [void]$assigned.Add($iv.VariablePath.UserPath)
                }
            }
        }

        $flaggedVars = @{}
        foreach ($v in $varNodes) {
            $up = $v.VariablePath.UserPath
            if ($v.VariablePath.IsDriveQualified -or $up.Contains(':')) { continue }   # $env:, $script:, $global:, $using:
            if ($assigned.Contains($up)) { continue }
            if ($flaggedVars.ContainsKey($up)) { continue }
            $flaggedVars[$up] = $true
            $issues += ("`$" + $up + " is read but never assigned. The only input is `$CommandInput - map it first (e.g. `$" + $up + " = `$CommandInput.Trim()).")
        }

        # Soft warning (not a hard gate): a hashtable 'model' key set to a string literal means
        # the feature hardcodes a model instead of calling (Get-GenAIDefaultModel), so a central
        # model change won't reach it.  Also validate gateway bodies against the STARK spec keys.
        $starkKeys = @('model', 'messages', 'max_tokens', 'stream', 'temperature')
        $htNodes = $ast.FindAll({ param($n) $n -is [System.Management.Automation.Language.HashtableAst] }, $true)
        foreach ($ht in $htNodes) {
            $keys = @()
            foreach ($pair in $ht.KeyValuePairs) {
                $keyText = $pair.Item1.Extent.Text.Trim("'`" ")
                $keys += $keyText
                if ($keyText -ieq 'model' -and $pair.Item2.Extent.Text -match '^\s*[''"]') {
                    $warnings += ("Hardcodes a model (" + $pair.Item2.Extent.Text.Trim() + "). Prefer (Get-GenAIDefaultModel) so a central model change applies.")
                }
            }
            # A hashtable with BOTH model and messages keys is a gateway body: validate against
            # the STARK ChatCompletionRequest schema (documented keys only).
            $hasModel = @($keys | Where-Object { $_ -ieq 'model' }).Count -gt 0
            $hasMessages = @($keys | Where-Object { $_ -ieq 'messages' }).Count -gt 0
            if ($hasModel -and $hasMessages) {
                foreach ($k in $keys) {
                    if (@($starkKeys | Where-Object { $_ -ieq $k }).Count -eq 0) {
                        $warnings += ("Gateway body key '" + $k + "' is not in the STARK API spec (documented: model, messages, max_tokens, stream, temperature). It may be ignored or rejected.")
                    }
                }
            }
        }
    }

    # PSScriptAnalyzer gate (Error severity only): catches "dead on arrival" bugs the hand-rolled
    # AST checks above cannot see - e.g. `$host = $CommandInput.Trim()`, which IS assigned before
    # use (so the unassigned-variable gate above lets it through) but throws at runtime because
    # $host is a read-only automatic variable. Only run when the code actually parsed (a syntax
    # error is already reported above and takes priority); see Get-GenAIScriptAnalyzerIssues for
    # why this is Error-only and why it can never throw or become a hard dependency.
    if (-not ($parseErrors -and $parseErrors.Count -gt 0)) {
        try {
            $issues += @(Get-GenAIScriptAnalyzerIssues -Code $fullCode)
        } catch {
            Write-Verbose "PSScriptAnalyzer check failed unexpectedly; skipping. $_"
        }
    }

    # --- Text-level scans (run even when parsing failed) ---
    if (-not [string]::IsNullOrWhiteSpace($rawBody)) {
        if ($commandType -eq 'Prompt' -and $rawBody -match '(?i)Invoke-GenAI(Rest|Stream)Call') {
            $warnings += 'Prompt-type body calls the gateway itself; the dispatcher already sends the returned prompt to the AI (double call).'
        }

        # Usage-text / registered-name cross-check: 9 of 20 battery generations wrote a working
        # "Usage: /xxx ..." hint whose slash-command name did NOT match the name this feature
        # actually registers under (e.g. body says "Usage: /ip <address>" while the command
        # registers as /testipv4, from the real F06-R2 fixture). A user who types exactly what the
        # feature itself told them to type gets "unknown command". This is a WARNING, not a hard
        # issue: F06-R2 is otherwise a clean, working generation (0 issues) - the code runs
        # correctly under its real name - so failing it outright would punish a cosmetic label
        # mismatch as hard as a broken feature. The review screen already shows the assembled
        # diff (including the true /command name), so surfacing a NOTE lets the human judge
        # whether it matters, and the model can trivially fix it on request if it does. Scoped to
        # "Usage:" text specifically (not any "/word" in the body) so a feature that legitimately
        # references another real command in passing - "see /help for options" - is not flagged;
        # -ExistingCommands is still consulted as a second escape hatch for a Usage: line that
        # intentionally points at another genuine command.
        $flaggedUsageMismatch = @{}
        foreach ($um in [regex]::Matches($rawBody, '(?i)Usage:\s*/(\w+)')) {
            $usageCmd = ($um.Groups[1].Value -replace '[^a-zA-Z0-9]', '').ToLower()
            if (-not $usageCmd -or $usageCmd -eq $command) { continue }
            if ($ExistingCommands -contains $usageCmd) { continue }
            if ($flaggedUsageMismatch.ContainsKey($usageCmd)) { continue }
            $flaggedUsageMismatch[$usageCmd] = $true
            $warnings += ("Usage text says '/" + $um.Groups[1].Value + "' but this feature registers as '/" + $command + "'. A user who types what the usage line says will get 'unknown command'.")
        }
    }

    return [pscustomobject]@{
        Command       = $command
        Description   = $desc
        DescEscaped   = $descEscaped
        CommandType   = $commandType
        TestHint      = $testHint
        FullCode      = $fullCode
        Issues        = @($issues)
        Warnings      = @($warnings)
        WillOverwrite = $willOverwrite
    }
}
