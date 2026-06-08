function Test-GenAIFeatureBody {
    <#
    .SYNOPSIS
        Parses a /buildfeature model response, assembles the full feature file, and validates it.
    .DESCRIPTION
        Pure helper for New-GenAIFeature. Extracts the COMMAND/DESCRIPTION and the longest fenced
        code block from the model's text, assembles the global: function + Register call exactly as
        it will be written to disk, and validates it with the PowerShell AST (no external URLs,
        correct Invoke-GenAIRestCall params, no @args, no re-declared scaffold), returning issues
        (hard, trigger a retry) and warnings (soft, shown as NOTE). No I/O, no gateway calls.
    .PARAMETER AiText
        The raw model response text.
    .PARAMETER FeatureName
        The human-supplied function name (used for the command fallback and the wrapper).
    .PARAMETER Description
        The original feature request (used as a description/help fallback).
    .PARAMETER ExistingCommands
        The currently-registered slash-command names, used to compute WillOverwrite.
    .OUTPUTS
        [pscustomobject] with Command, Description, DescEscaped, FullCode, Issues, Warnings, WillOverwrite.
    .NOTES
        Windows PowerShell 5.1. Private (not exported).
    #>
    [CmdletBinding()]
    param(
        [string]$AiText,
        [string]$FeatureName,
        [string]$Description,
        [string[]]$ExistingCommands = @()
    )

    # --- Extract COMMAND (with fallback derived from the function name) ---
    $command = ''
    $mC = [regex]::Match($AiText, '(?m)^\s*COMMAND:\s*(\S+)')
    if ($mC.Success) { $command = $mC.Groups[1].Value }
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
    $mD = [regex]::Match($AiText, '(?m)^\s*DESCRIPTION:\s*(.+)$')
    if ($mD.Success) { $desc = $mD.Groups[1].Value.Trim() }
    if ([string]::IsNullOrWhiteSpace($desc)) {
        $desc = $Description
        if ($desc.Length -gt 80) { $desc = $desc.Substring(0, 80) }
    }
    $descEscaped = $desc.Replace("'", "''")

    # --- Extract the body: take the LONGEST fenced block (robust against prose) ---
    $rawBody = ''
    $blocks = [regex]::Matches($AiText, '(?s)```[^\n]*\n(.*?)```')
    if ($blocks.Count -gt 0) {
        $best = $blocks[0]
        foreach ($m in $blocks) {
            if ($m.Groups[1].Value.Length -gt $best.Groups[1].Value.Length) { $best = $m }
        }
        $rawBody = $best.Groups[1].Value
    }
    $rawBody = ($rawBody -replace "`r`n", "`n").Trim()
    # If the model echoed the COMMAND/DESCRIPTION lines inside the block, drop them.
    $rawBody = ($rawBody -replace '(?im)^\s*(COMMAND|DESCRIPTION)\s*:.*\n?', '').Trim()

    $issues   = @()
    $warnings = @()

    if ([string]::IsNullOrWhiteSpace($rawBody)) {
        $issues += "No code body found. Return the body inside a single ```powershell block."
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
        Generated by /buildfeature on $genDate. Windows PowerShell 5.1.
    #>
    [CmdletBinding()]
    param([string]`$CommandInput)

$bodyForFile
}

Register-GenAISlashCommand -Name '$command' -Description '$descEscaped' -Type 'Action' -Action {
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

        # Inspect calls: Invoke-GenAIRestCall may only use -Endpoint/-Method/-Body; flag @args; warn on ConvertTo-Json.
        $cmdNodes = $ast.FindAll({ param($n) $n -is [System.Management.Automation.Language.CommandAst] }, $true)
        foreach ($c in $cmdNodes) {
            $cn = $c.GetCommandName()
            if ($cn -and $cn -ieq 'Invoke-GenAIRestCall') {
                foreach ($el in $c.CommandElements) {
                    if ($el -is [System.Management.Automation.Language.CommandParameterAst]) {
                        if ($el.ParameterName -notin @('Endpoint', 'Method', 'Body')) {
                            $issues += ("Invoke-GenAIRestCall has no -" + $el.ParameterName + " parameter. Use only -Endpoint, -Method, -Body (a hashtable).")
                        }
                    }
                }
            }
            if ($cn -and $cn -ieq 'ConvertTo-Json') {
                $warnings += "Uses ConvertTo-Json — confirm it is not double-serializing the gateway body."
            }
        }

        $varNodes = $ast.FindAll({ param($n) $n -is [System.Management.Automation.Language.VariableExpressionAst] }, $true)
        foreach ($v in $varNodes) {
            if ($v.Splatted -and $v.VariablePath.UserPath -ieq 'args') {
                $issues += "Do not use @args. The body receives `$CommandInput."
                break
            }
        }

        # Soft warning (not a hard gate): a hashtable 'model' key set to a string literal means
        # the feature hardcodes a model instead of calling (Get-GenAIDefaultModel), so a central
        # model change won't reach it.
        $htNodes = $ast.FindAll({ param($n) $n -is [System.Management.Automation.Language.HashtableAst] }, $true)
        foreach ($ht in $htNodes) {
            foreach ($pair in $ht.KeyValuePairs) {
                $keyText = $pair.Item1.Extent.Text.Trim("'`" ")
                if ($keyText -ieq 'model' -and $pair.Item2.Extent.Text -match '^\s*[''"]') {
                    $warnings += ("Hardcodes a model (" + $pair.Item2.Extent.Text.Trim() + "). Prefer (Get-GenAIDefaultModel) so a central model change applies.")
                }
            }
        }
    }

    return [pscustomobject]@{
        Command       = $command
        Description   = $desc
        DescEscaped   = $descEscaped
        FullCode      = $fullCode
        Issues        = @($issues)
        Warnings      = @($warnings)
        WillOverwrite = $willOverwrite
    }
}
