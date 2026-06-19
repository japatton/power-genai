function Invoke-GenAIChatTurn {
    <#
    .SYNOPSIS
        Runs one AI conversation turn (stream with buffered fallback) emitting display lines via a callback.
    .DESCRIPTION
        The shared AI path for both the classic REPL and the TUI: builds the outbound messages
        from $script:genAIChatHistory plus the new user turn, bounds them with
        Limit-GenAIHistory, streams via Invoke-GenAIStreamCall (each completed line delivered to
        -OnLine as Text+Color through ConvertTo-GenAIStreamLine), falls back to the buffered
        Invoke-GenAIRestCall on any streaming failure, captures usage into
        $script:genAILastUsage, and commits BOTH turns to history only on success. Returns the
        assistant text, or $null when the turn failed (history untouched).
    .PARAMETER UserInput
        The user's message (or a Prompt-command's composed prompt).
    .PARAMETER MaxHistoryTokens
        Approximate token budget for the outbound trim.
    .PARAMETER OnLine
        Scriptblock invoked as & $OnLine $text $color $segments for each display line (string, ConsoleColor name, optional segment array).
    .EXAMPLE
        $reply = Invoke-GenAIChatTurn -UserInput $userInput -MaxHistoryTokens 12000 -OnLine { param($Text,$Color) Write-Host $Text -ForegroundColor $Color }
    .NOTES
        PowerShell 7.6+. Private (not exported). Reads/writes the session script-scope chat state.
    #>
    [CmdletBinding()]
    param(
        [Parameter(Mandatory = $true)][string]$UserInput,
        [int]$MaxHistoryTokens = 12000,
        [Parameter(Mandatory = $true)][scriptblock]$OnLine
    )

    # Build the outbound messages with the new user turn, but do NOT commit it to history
    # until the call succeeds (a failed call must not poison the next request).
    # One-shot attachment: becomes part of THIS user turn (and its history record); cleared
    # only after a successful turn so a failed call keeps it for retry.
    $effectiveInput = $UserInput
    if ($script:genAIPendingAttachment) {
        $att = $script:genAIPendingAttachment
        $fence = [string]([char]96) * 3
        $effectiveInput = "[Attached file: $($att.Path)]`n$fence`n$($att.Content)`n$fence`n`n$UserInput"
    }
    $outbound = @($script:genAIChatHistory) + @{ role = "user"; content = $effectiveInput }
    $sendMessages = @(Limit-GenAIHistory -Messages $outbound -MaxApproxTokens $MaxHistoryTokens)
    $systemPrompt = Get-GenAISystemPrompt
    if (-not [string]::IsNullOrWhiteSpace($systemPrompt)) {
        $sendMessages = @(@{ role = 'system'; content = $systemPrompt }) + $sendMessages
    }
    $body = @{ model = $script:genAIActiveModel; messages = $sendMessages }
    $script:genAILastUsage = $null

    # CLI-kind providers (claude): stream via stream-json when enabled, else buffered - mirroring
    # the HTTP path's stream-with-fallback.
    if ($script:genAIProvider -and $script:genAIProvider.Kind -eq 'cli') {
        $aiText = $null
        if ($script:genAIStreamEnabled) {
            try {
                $script:genAIStreamState = @{ Buf = ''; InCode = $false }
                $aiText = Invoke-GenAIClaudeTurn -UserInput $effectiveInput -OnChunk {
                    param($t)
                    $rc = ConvertTo-GenAIStreamLine -State $script:genAIStreamState -Text $t
                    $script:genAIStreamState = $rc.State
                    foreach ($l in $rc.Lines) { & $OnLine $l.Text $l.Color $l.Segments }
                }
                $rEnd = ConvertTo-GenAIStreamLine -State $script:genAIStreamState -Flush
                foreach ($l in $rEnd.Lines) { & $OnLine $l.Text $l.Color $l.Segments }
            } catch {
                & $OnLine '(claude streaming unavailable, using a standard request)' 'DarkGray'
                $aiText = $null
            }
        }
        if ($null -eq $aiText) {
            try {
                $aiText = Invoke-GenAIClaudeTurn -UserInput $effectiveInput
            } catch {
                & $OnLine ("Provider error: " + $_.Exception.Message) 'Red'
                return $null
            }
            $lineState = @{ Buf = ''; InCode = $false }
            $r = ConvertTo-GenAIStreamLine -State $lineState -Text ($aiText + "`n")
            foreach ($l in $r.Lines) { & $OnLine $l.Text $l.Color $l.Segments }
            $rEnd = ConvertTo-GenAIStreamLine -State $r.State -Flush
            foreach ($l in $rEnd.Lines) { & $OnLine $l.Text $l.Color $l.Segments }
        }
        $script:genAIChatHistory = $outbound + @{ role = "assistant"; content = $aiText }
        $script:genAIPendingAttachment = $null
        Add-GenAISessionUsage -Usage $script:genAILastUsage
        return $aiText
    }

    $aiText = $null
    $streamed = $false
    if ($script:genAIStreamEnabled) {
        try {
            $script:genAIStreamState = @{ Buf = ''; InCode = $false }
            $aiText = Invoke-GenAIStreamCall -Endpoint "chat/completions" -Body $body -IncludeUsage:$script:genAIShowTokens -OnChunk {
                param($t)
                $r = ConvertTo-GenAIStreamLine -State $script:genAIStreamState -Text $t
                $script:genAIStreamState = $r.State
                foreach ($l in $r.Lines) { & $OnLine $l.Text $l.Color $l.Segments }
            }
            $rEnd = ConvertTo-GenAIStreamLine -State $script:genAIStreamState -Flush
            foreach ($l in $rEnd.Lines) { & $OnLine $l.Text $l.Color $l.Segments }
            $streamed = $true
        } catch {
            & $OnLine '(streaming unavailable, using a standard request)' 'DarkGray'
            $aiText = $null
        }
    }

    if (-not $streamed) {
        try {
            $response = Invoke-GenAIRestCall -Endpoint "chat/completions" -Method "Post" -Body $body
        } catch {
            $errMsg = $_.Exception.Message
            try { $hint = Get-GenAIGatewayErrorHint -ErrorRecord $_ } catch { $hint = $null }
            if ($hint) { $errMsg = $hint.Hint }
            & $OnLine ("Gateway error: " + $errMsg) 'Red'
            return $null
        }
        if ($response -and $response.choices) {
            $aiText = $response.choices[0].message.content
            if ($null -ne $response.usage) { $script:genAILastUsage = $response.usage }
            $lineState = @{ Buf = ''; InCode = $false }
            $r = ConvertTo-GenAIStreamLine -State $lineState -Text ($aiText + "`n")
            foreach ($l in $r.Lines) { & $OnLine $l.Text $l.Color $l.Segments }
            $rEnd = ConvertTo-GenAIStreamLine -State $r.State -Flush
            foreach ($l in $rEnd.Lines) { & $OnLine $l.Text $l.Color $l.Segments }
        } else {
            & $OnLine 'No usable response from the gateway.' 'Red'
            return $null
        }
    }

    if ($null -ne $aiText) {
        $script:genAIChatHistory = $outbound + @{ role = "assistant"; content = $aiText }
        $script:genAIPendingAttachment = $null
        Add-GenAISessionUsage -Usage $script:genAILastUsage
    }
    return $aiText
}
