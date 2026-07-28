function New-GenAIFeature {
    <#
    .SYNOPSIS
        Generates, validates, and registers a new slash-command feature with the AI (the /buildfeature command).
    .DESCRIPTION
        The agentic code-generation feature. Prompts the model to write ONLY the body of a new
        command (the tool supplies the function wrapper, param block, and Register-GenAISlashCommand
        deterministically), validates the assembled code with the PowerShell AST, and retries up to
        three times. On success it shows a numbered preview and a confirm-before-save gate, writes
        the file to the module's Public folder, and appends an audit record. Type /reload to activate.
    .PARAMETER Description
        Natural-language description of the feature to build.
    .PARAMETER Model
        Model id used for the build conversation; defaults to (Get-GenAIDefaultModel).
    .EXAMPLE
        New-GenAIFeature -Description "show the current weather for a city via the gateway"
    .NOTES
        PowerShell 7.6+. Registered as the /buildfeature slash command. IL5 governance: keeps
        a human confirm-before-save gate and an append-only JSONL audit log
        (<ModuleBase>\Logs\buildfeature-audit.jsonl) — do not remove these.
    #>
    [CmdletBinding()]
    param(
        [string]$Description,
        [string]$Model = (Get-GenAIDefaultModel)
    )

    if ([string]::IsNullOrWhiteSpace($Description)) {
        Write-GenAIOutput -Text "`n• Please provide a description of the feature you want.`n" -Color Red
        return
    }

    # --- Optional "--example <command>": inject an existing command's source as a reference ---
    $exampleUsed = ''
    $exampleSource = ''
    if ($Description -match '(?i)(^|\s)--example\s+(\S+)') {
        $exampleUsed = $Matches[2].TrimStart('/').ToLower()
        $Description = ($Description -replace '(?i)(^|\s)--example\s+\S+', ' ').Trim()
        if ($script:GenAISlashCommands -and $script:GenAISlashCommands.ContainsKey($exampleUsed)) {
            $fn = Get-GenAIActionFunction -Action $script:GenAISlashCommands[$exampleUsed].Action
            if ($fn) {
                $cmdInfo = Get-Command -Name $fn -ErrorAction SilentlyContinue
                if ($cmdInfo -and $cmdInfo.Definition) {
                    $def = [string]$cmdInfo.Definition
                    if ($def.Length -gt 4096) { $def = $def.Substring(0, 4096) }
                    $exampleSource = $def
                }
            }
        }
        if ([string]::IsNullOrWhiteSpace($exampleSource)) {
            Write-GenAIOutput -Text ("• Could not resolve --example '" + $exampleUsed + "'; continuing without it.") -Color Yellow
        }
        if ([string]::IsNullOrWhiteSpace($Description)) {
            Write-GenAIOutput -Text "`n• Please describe the feature too (not just --example <command>).`n" -Color Red
            return
        }
    }

    # Resolve paths from the module object, NOT $PSScriptRoot: after /reload the functions
    # are rebuilt from [scriptblock]::Create(), which leaves $PSScriptRoot empty. The module
    # object persists across reload, so ModuleBase is reliable.
    $module = Get-Module PowerGenAI
    if ($module -and $module.ModuleBase) {
        $publicPath = Join-Path -Path $module.ModuleBase -ChildPath 'Public'
        $logPath    = Join-Path -Path $module.ModuleBase -ChildPath 'Logs'
    } elseif ($PSScriptRoot) {
        $publicPath = $PSScriptRoot
        $logPath    = Join-Path -Path $PSScriptRoot -ChildPath 'Logs'
    } else {
        Write-GenAIOutput -Text "`n• Could not resolve the PowerGenAI module path. Is the module imported?`n" -Color Red
        return
    }
    if (-not (Test-Path -Path $publicPath)) {
        Write-GenAIOutput -Text "`n• Public folder not found at: $publicPath`n" -Color Red
        return
    }

    # The function name is the only "creative" naming the human supplies; the scaffold owns the rest.
    Write-GenAIOutput -Text ""
    $FeatureName = Read-GenAIPrompt -Prompt "Enter a function name (e.g., Invoke-ServerPing)"
    if ([string]::IsNullOrWhiteSpace($FeatureName)) { $FeatureName = "Invoke-NewFeature" }
    $FeatureName = $FeatureName -replace '[^a-zA-Z0-9\-]', ''
    if (-not ($FeatureName -match '-')) { $FeatureName = "Invoke-$FeatureName" }

    # Documented STARK knobs: low temperature for deterministic codegen, generous output cap.
    $buildTemperature = 0.2
    $buildMaxTokens   = 4000
    # Probe once per session whether the gateway honours response_format JSON mode.
    # The cli provider uses fence mode only (no response_format support); skip the probe.
    if ($script:genAIProvider -and $script:genAIProvider.Kind -eq 'cli') {
        $jsonMode = $false
    } else {
        $jsonMode = Test-GenAIJsonModeSupport
    }
    Write-GenAIOutput -Text "`n• Designing feature [$FeatureName]..." -Color DarkGray
    if ($jsonMode) { Write-GenAIOutput -Text "• JSON mode: on (structured envelope)" -Color DarkGray }
    else { Write-GenAIOutput -Text "• JSON mode: unavailable, using the fence contract" -Color DarkGray }

    # Mode-dependent prompt assembly: the contract core + STARK API card + format contract + worked example.
    $contractCore = @'
You are a PowerShell 7 (pwsh) engineer writing ONE feature for an existing CLI.

You write ONLY the BODY of a function. The CLI supplies the function wrapper, the parameter
block, and the slash-command registration. Do NOT write a function declaration, a param()
block, [CmdletBinding()], or Register-GenAISlashCommand. Write only the statements that go
inside the function.

Contract:
- Your code runs inside a function that already declares:  param([string]$CommandInput)
- $CommandInput is the user's argument string and may be empty. Handle the empty case.
- $CommandInput is the ONLY input. If you need a path, host, name, or other value, ASSIGN it
  from $CommandInput first (e.g. $path = $CommandInput.Trim()). NEVER read a variable you have
  not assigned in the body.
- Show results by writing them (Write-Host, or just emit a string/object). Output is shown.
- PowerShell 7 (pwsh). Modern syntax (??, ?., ternary) is allowed.
- Use ONLY commands that exist in PowerShell 7 (pwsh) on Windows (or this CLI's documented
  gateway helper). Double-check parameter names - invalid parameters fail validation.
- Do NOT write comment-based help (a <# ... #> block) or function header comments; the CLI adds help.
'@

    $starkCard = @'

Gateway contract (STARK API, OpenAI-compatible):
- POST chat/completions via: Invoke-GenAIRestCall -Endpoint 'chat/completions' -Body <hashtable>
- The ONLY documented body keys are: model, messages, max_tokens, stream, temperature.
  Do not use other keys (e.g. response_format, tools) in generated features.
- messages is an array of @{ role = '...'; content = '...' } hashtables; content is a string.
- Pass a RAW hashtable to -Body; never ConvertTo-Json it.
- Model id: always (Get-GenAIDefaultModel).
- Errors you may see: 400 bad body, 403 model scope, 404 model not enabled, 429 rate limit, 502 upstream.
'@

    if ($jsonMode) {
        $formatContract = @'

Return EXACTLY one JSON object (no markdown, no fences, no other text):
{
  "command": "<one lowercase word>",
  "description": "<one short line>",
  "commandType": "Action" or "Prompt",
  "body": "<the PowerShell function body as a single JSON string>",
  "testHint": "/<command> <example argument>"
}
commandType "Action" = the body runs locally and prints its own output.
commandType "Prompt" = the body RETURNS a prompt string and the CLI sends it to the AI
(use Prompt when the feature's job is to compose a question/analysis for the model).
'@
        $workedExample = @'

Worked example for "ask the AI a one-off question":
{"command":"ask","description":"Ask the AI a one-off question","commandType":"Action","body":"if ([string]::IsNullOrWhiteSpace($CommandInput)) {\n    Write-Host \"Usage: /ask <question>\" -ForegroundColor Yellow\n    return\n}\n$body = @{\n    model    = (Get-GenAIDefaultModel)\n    messages = @( @{ role = 'user'; content = $CommandInput } )\n}\n$response = Invoke-GenAIRestCall -Endpoint 'chat/completions' -Body $body\nif ($response) {\n    Write-Host $response.choices[0].message.content -ForegroundColor White\n}","testHint":"/ask what is dns"}
'@
    } else {
        $formatContract = @'

Return EXACTLY this, and nothing else:
COMMAND: <one lowercase word, the slash-command name>
DESCRIPTION: <one short line>
COMMANDTYPE: Action or Prompt
TESTHINT: /<command> <example argument>

```powershell
<the function body only>
```
COMMANDTYPE Action = the body runs locally and prints its own output.
COMMANDTYPE Prompt = the body RETURNS a prompt string and the CLI sends it to the AI.
'@
        $workedExample = @'

Worked example for "ask the AI a one-off question":
COMMAND: ask
DESCRIPTION: Ask the AI a one-off question
COMMANDTYPE: Action
TESTHINT: /ask what is dns

```powershell
if ([string]::IsNullOrWhiteSpace($CommandInput)) {
    Write-Host "Usage: /ask <question>" -ForegroundColor Yellow
    return
}
$body = @{
    model    = (Get-GenAIDefaultModel)
    messages = @( @{ role = 'user'; content = $CommandInput } )
}
$response = Invoke-GenAIRestCall -Endpoint 'chat/completions' -Body $body
if ($response) {
    Write-Host $response.choices[0].message.content -ForegroundColor White
}
```
'@
    }

    $systemPrompt = $contractCore + $starkCard + $formatContract + $workedExample

    if (-not [string]::IsNullOrWhiteSpace($exampleSource)) {
        $systemPrompt += ("`n`nReference implementation (an existing command in this CLI; mimic its patterns):`n" + $exampleSource)
    }

    $userPrompt = "Feature request: " + $Description + "`n`nWrite the function body following the contract and format above."

    $chatHistory = @(
        @{ role = 'system'; content = $systemPrompt },
        @{ role = 'user';   content = $userPrompt }
    )

    $maxAttempts    = 3
    $maxApiFailures = 3
    $attempt        = 0
    $apiFailures    = 0
    $done           = $false

    # Audit fields are seeded here so the record is always complete, even on early failure.
    # NOTE: this must NOT be named $description (any case) - PowerShell variable names are
    # case-insensitive, so a local $description silently collides with, and blanks, the
    # -Description PARAMETER above ($Description). That collision once shipped for real: it
    # blanked the user's original request before the generation loop even started, so every
    # generated file's "Original request:" line and the registered command's -Description came
    # out empty. $parsedDescription holds the MODEL's extracted/fallback description (for the
    # audit log's `description` field); the user's original request stays in $Description,
    # untouched, for the whole function.
    $command      = ''
    $parsedDescription = ''
    $fullCode     = ''
    $issues       = @()
    $warnings     = @()
    $decision     = 'failed'
    $savedPath    = ''
    $willOverwrite = $false
    $commandType  = 'Action'
    $testHint     = ''
    $critiqueRounds = 0
    $lastCritique   = @()
    $lastIssues     = @()

    while (-not $done -and $attempt -lt $maxAttempts) {
        $attempt++
        if ($attempt -gt 1) { Write-GenAIOutput -Text ("`n• Attempt $attempt of $maxAttempts...") -Color DarkGray }

        # http: build body with response_format when JSON mode is active; cli: Invoke-GenAIBuildCall
        # handles the stateless one-shot path and ignores temperature/max_tokens.
        $buildMessages = $chatHistory
        if ($jsonMode -and -not ($script:genAIProvider -and $script:genAIProvider.Kind -eq 'cli')) {
            # Attach response_format for http providers only: pass via a wrapper body that
            # Invoke-GenAIRestCall receives when we are NOT in cli mode.
            $httpBody = @{ model = $Model; messages = $buildMessages; temperature = $buildTemperature; max_tokens = $buildMaxTokens; response_format = @{ type = 'json_object' } }
        }

        Write-GenAIOutput -Text "`n• Generating with the model (this can take a few seconds)..." -Color DarkGray

        # Transport failures are distinct from "the model wrote bad code": they must not
        # silently consume a validation attempt.
        $aiText = $null
        $gatewayHint = $null
        # In the TUI, animate a spinner over the otherwise-silent generation. Stop it BEFORE any
        # render (the catch's error line; the success path's preview) per the spinner discipline.
        $genSpinner = $null
        if ($script:genAITuiActive -and $script:genAITuiState) {
            $genSpinner = Start-GenAISpinner -Row (Get-GenAITuiStatusRow -State $script:genAITuiState) -Col 3 -MaxLen ([Math]::Max(11, [Math]::Min(44, [int]$script:genAITuiState.Width - 4)))
        }
        try {
            if ($jsonMode -and -not ($script:genAIProvider -and $script:genAIProvider.Kind -eq 'cli')) {
                $response = Invoke-GenAIRestCall -Endpoint 'chat/completions' -Method 'Post' -Body $httpBody
                $aiText = [string]$response.choices[0].message.content
            } else {
                $aiText = Invoke-GenAIBuildCall -Messages $buildMessages -Model $Model -Temperature $buildTemperature -MaxTokens $buildMaxTokens
            }
        } catch {
            if ($genSpinner) { Stop-GenAISpinner -Job $genSpinner -Row (Get-GenAITuiStatusRow -State $script:genAITuiState) -Col 3 -Len ([Math]::Max(11, [Math]::Min(44, [int]$script:genAITuiState.Width - 4))); $genSpinner = $null }
            $aiText = $null
            $errMsg = $_.Exception.Message
            try { $gatewayHint = Get-GenAIGatewayErrorHint -ErrorRecord $_ } catch { $gatewayHint = $null }
            if ($gatewayHint) { $errMsg = $gatewayHint.Hint }
            Write-GenAIOutput -Text ("`n• Gateway error: " + $errMsg) -Color Red
        } finally {
            if ($genSpinner) { Stop-GenAISpinner -Job $genSpinner -Row (Get-GenAITuiStatusRow -State $script:genAITuiState) -Col 3 -Len ([Math]::Max(11, [Math]::Min(44, [int]$script:genAITuiState.Width - 4))); $genSpinner = $null }
        }

        if ($null -eq $aiText) {
            $apiFailures++
            $attempt--
            Write-GenAIOutput -Text ("• Gateway call failed (transport/proxy), not a code problem. ($apiFailures/$maxApiFailures)") -Color Red
            if ($apiFailures -ge $maxApiFailures) {
                Write-GenAIOutput -Text "• Giving up after repeated gateway failures.`n" -Color Red
                break
            }
            $waitSeconds = [Math]::Min(8, 2 * $apiFailures)
            if ($gatewayHint -and $gatewayHint.RetryAfterSeconds -gt 0) { $waitSeconds = $gatewayHint.RetryAfterSeconds }
            Start-Sleep -Seconds $waitSeconds
            continue
        }
        $chatHistory += @{ role = 'assistant'; content = $aiText }

        # --- Parse + validate the model output (extracted, unit-tested helper) ---
        $existing = @()
        if ($script:GenAISlashCommands) { $existing = @($script:GenAISlashCommands.Keys) }
        $v = Test-GenAIFeatureBody -AiText $aiText -FeatureName $FeatureName -Description $Description -ExistingCommands $existing

        $command       = $v.Command
        $parsedDescription = $v.Description
        $fullCode      = $v.FullCode
        $issues        = @($v.Issues)
        $warnings      = @($v.Warnings)
        $willOverwrite = $v.WillOverwrite
        $commandType   = $v.CommandType
        $testHint      = $v.TestHint
        if ($issues.Count -gt 0) { $lastIssues = $issues }

        if ($issues.Count -gt 0) {
            Write-GenAIOutput -Text ("• Validation found $($issues.Count) issue(s). Asking the model to revise...") -Color Yellow
            $issueText = (($issues | ForEach-Object { "- " + $_ }) -join "`n")
            if ($jsonMode) {
                $retryPrompt = @'
Your previous attempt needs changes:
__ISSUES__

Return EXACTLY one corrected JSON object with the same fields (command, description,
commandType, body, testHint) and no other text. The body must contain ONLY the function
body statements - no function declaration, no param() block, no [CmdletBinding()].
'@
            } else {
                $retryPrompt = @'
Your previous attempt needs changes:
__ISSUES__

Return COMMAND, DESCRIPTION, COMMANDTYPE, TESTHINT, and a single ```powershell block
containing ONLY the function body. Do not include a function declaration, param() block,
[CmdletBinding()], or Register-GenAISlashCommand - the CLI supplies those.
'@
            }
            $retryPrompt = $retryPrompt.Replace('__ISSUES__', $issueText)
            $chatHistory += @{ role = 'user'; content = $retryPrompt }
            continue
        }

        # --- Advisory critique on the fast model (static review; never blocks) ---
        $lastCritique = @(Get-GenAIFeatureCritique -Code $fullCode)
        # The critique is silent (0 concerns) both when it ran clean AND when it could not run at
        # all (e.g. GENAI_FAST_MODEL unresolved on the active provider - the ollama case that
        # motivated this notice). Left unflagged, that silence reads exactly like a passed review.
        # $script:genAICritiqueFailed is the side channel Get-GenAIFeatureCritique sets to
        # distinguish the two; this is advisory-only (never blocks/retries/fails the build), so it
        # is shown here at the call site rather than inside the helper - the helper's job is only
        # to report what happened, not to decide how /buildfeature's output should look.
        if ($script:genAICritiqueFailed) {
            Write-GenAIOutput -Text "• NOTE    : Advisory critique did not run (reviewer model unavailable) - this attempt was not reviewed." -Color Yellow
        }
        if ($lastCritique.Count -gt 0 -and $critiqueRounds -lt 1) {
            $critiqueRounds++
            $attempt--   # critique revisions do not consume generation attempts
            Write-GenAIOutput -Text ("• Critique found " + $lastCritique.Count + " concern(s). Asking for one revision...") -Color Yellow
            $critText = (($lastCritique | ForEach-Object { "- " + $_ }) -join "`n")
            $chatHistory += @{ role = 'user'; content = ("A code reviewer flagged these runtime concerns:`n" + $critText + "`n`nRevise the body to address them. Keep the same output format as before.") }
            continue
        }

        # --- Confirm-before-save gate (human-in-the-loop; required for IL5) ---
        Write-GenAIOutput -Text "`n• Validation passed. Review the generated feature:" -Color Green
        Write-GenAIOutput -Text ("-" * 60) -Color DarkGray
        $lineNo = 1
        foreach ($line in ($fullCode -split "`n")) {
            Write-GenAIOutput -Text ("{0,4}: {1}" -f $lineNo, ($line -replace "`r", '')) -Color Gray
            $lineNo++
        }
        Write-GenAIOutput -Text ("-" * 60) -Color DarkGray
        Write-GenAIOutput -Text ("• Command : /$command") -Color Cyan
        Write-GenAIOutput -Text ("• File    : " + (Join-Path -Path $publicPath -ChildPath ($FeatureName + '.ps1'))) -Color Cyan
        if ($willOverwrite) { Write-GenAIOutput -Text ("• WARNING : /$command already exists and WILL be overwritten.") -Color Yellow }
        foreach ($w in $warnings) { Write-GenAIOutput -Text ("• NOTE    : " + $w) -Color Yellow }

        foreach ($ci in $lastCritique) { Write-GenAIOutput -Text ("• REVIEW  : " + $ci) -Color Yellow }
        $targetPreview = Join-Path -Path $publicPath -ChildPath ($FeatureName + '.ps1')
        if (Test-Path -LiteralPath $targetPreview) {
            $oldContent = Get-Content -LiteralPath $targetPreview -Raw
            Write-GenAIOutput -Text "• Overwrite diff (old - / new +):" -Color Yellow
            foreach ($dl in @(Get-GenAIDiffPreview -OldText $oldContent -NewText $fullCode)) {
                $col = 'DarkGray'
                if ($dl.StartsWith('+')) { $col = 'Green' } elseif ($dl.StartsWith('-')) { $col = 'DarkRed' }
                Write-GenAIOutput -Text ("    " + $dl) -Color $col
            }
        }

        $confirm = Read-GenAIPrompt -Prompt "Save and register this feature? (y/N)"
        if ($confirm -match '^(?i)(y|yes)$') {
            $targetPath = Join-Path -Path $publicPath -ChildPath ($FeatureName + '.ps1')
            Set-Content -Path $targetPath -Value $fullCode -Encoding UTF8
            $savedPath = $targetPath
            $decision = 'saved'
            Write-GenAIOutput -Text ("`n• Saved to: " + $targetPath) -Color Green
            Write-GenAIOutput -Text "• Type /reload to activate it.`n" -Color Yellow
            if (-not [string]::IsNullOrWhiteSpace($testHint)) {
                Write-GenAIOutput -Text ("• Try     : " + $testHint + "   (type it yourself - nothing runs automatically)") -Color Cyan
            }
        } else {
            $decision = 'aborted'
            Write-GenAIOutput -Text "`n• Aborted. Nothing was written.`n" -Color Yellow
        }
        $done = $true
    }

    if (-not $done -and $decision -ne 'aborted' -and $decision -ne 'saved') {
        $decision = 'failed'
        Write-GenAIOutput -Text "`n• Validation did not pass after $maxAttempts attempts - nothing was saved. Last issues:" -Color Red
        foreach ($i in @($lastIssues | Select-Object -First 5)) { Write-GenAIOutput -Text ("    - " + $i) -Color Red }
    }

    # --- Audit log: append-only JSONL of (prompt, output, decision). Required for IL5 traceability. ---
    try {
        if (-not (Test-Path -Path $logPath)) { New-Item -ItemType Directory -Path $logPath -Force | Out-Null }
        $auditFile = Join-Path -Path $logPath -ChildPath 'buildfeature-audit.jsonl'
        $record = [pscustomobject][ordered]@{
            timestampUtc = (Get-Date).ToUniversalTime().ToString('o')
            user         = $env:USERNAME
            featureName  = $FeatureName
            command      = $command
            description  = $parsedDescription
            request      = $Description
            model        = $Model
            provider     = $(if ($script:genAIProvider) { $script:genAIProvider.Name } else { 'stark' })
            attempts     = $attempt
            decision     = $decision
            savedPath    = $savedPath
            issues       = $issues
            warnings     = $warnings
            commandType    = $commandType
            jsonMode       = [bool]$jsonMode
            testHint       = $testHint
            critiqueIssues = @($lastCritique)
            exampleUsed    = $exampleUsed
            generated      = $fullCode
        }
        Add-Content -Path $auditFile -Value ($record | ConvertTo-Json -Depth 6 -Compress) -Encoding UTF8
    } catch {
        Write-GenAIOutput -Text ("• (Audit log write failed: " + $_.Exception.Message + ")") -Color DarkYellow
    }
}

Register-GenAISlashCommand -Name 'buildfeature' -Description 'Generate, validate, and register a new CLI feature' -Type 'Action' -Action {
    param($CommandInput)
    New-GenAIFeature -Description $CommandInput
}
