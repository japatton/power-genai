function Get-GenAIFeatureSystemPrompt {
    <#
    .SYNOPSIS
        Assembles the /buildfeature system prompt (contract + gateway card + format contract +
        worked example), in either JSON-envelope or fence mode.
    .DESCRIPTION
        Pure helper for New-GenAIFeature, extracted so the ~100-line prompt blob can be tested on
        its own. Concatenates four sections - the shared contract core, the STARK gateway API
        card, the mode-dependent format contract, and the mode-dependent worked example - and
        optionally appends a "Reference implementation" block built from an existing command's
        source (the --example flag). No IO, no network, no module state: given the same inputs it
        always returns the same string.
    .PARAMETER JsonMode
        When set, assembles the JSON-envelope format contract and worked example (used when the
        active provider's gateway honours response_format: json_object). When absent, assembles
        the fenced ```powershell format contract and worked example instead. The two variants are
        two encodings of the SAME contract and must be kept in step.
    .PARAMETER ExampleSource
        Optional source text of an existing command (from --example <command>), appended as a
        "Reference implementation" block so the model can mimic an established pattern. Ignored
        when null, empty, or all-whitespace.
    .OUTPUTS
        [string] the fully assembled system prompt.
    .EXAMPLE
        Get-GenAIFeatureSystemPrompt -JsonMode
    .EXAMPLE
        Get-GenAIFeatureSystemPrompt -ExampleSource $existingCommandSource
    .NOTES
        PowerShell 7.6+. Private (not exported).
    #>
    [CmdletBinding()]
    param(
        [switch]$JsonMode,
        [string]$ExampleSource = ''
    )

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

    if ($JsonMode) {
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

    if (-not [string]::IsNullOrWhiteSpace($ExampleSource)) {
        $systemPrompt += ("`n`nReference implementation (an existing command in this CLI; mimic its patterns):`n" + $ExampleSource)
    }

    return $systemPrompt
}
