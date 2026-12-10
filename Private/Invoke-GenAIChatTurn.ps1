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

        A forced /recall name (Update-GenAIRecallBlock consumes $script:genAIRecallForced
        unconditionally at the start of every turn, since it must be available for THIS turn's
        recall computation whether or not the call ends up succeeding) is snapshotted before that
        consume and requeued into $script:genAIRecallForced on any exit that does not commit to
        history - mirroring $script:genAIPendingAttachment, which likewise survives a failed turn so
        /retry can use it again. A successful commit (or an interrupt that keeps a non-empty partial)
        leaves the consume in place, i.e. the forced name is spent exactly like the attachment.

        Recall is scored against -UserInput ONLY, never the attachment-prepended text that is actually
        sent (see the call site's comment): a staged file is data, and hundreds of tokens of it drowns
        the intent signal in the user's own words.
    .PARAMETER UserInput
        The user's message (or a Prompt-command's composed prompt).
    .PARAMETER MaxHistoryTokens
        Approximate token budget for the outbound trim. Zero (the default) asks
        Get-GenAIHistoryBudget, which is where the real default lives.
    .PARAMETER OnLine
        Scriptblock invoked as & $OnLine $text $color $segments for each display line (string, ConsoleColor name, optional segment array).
    .PARAMETER OnPartial
        Optional. Invoked after every streamed chunk as & $OnPartial $line, where $line is the
        unfinished line as @{ Text; Color; Segments } (Get-GenAIStreamPartialLine) or $null when
        nothing provisional should be showing. The finished line still arrives through -OnLine.
        Only the TUI passes it; without it a reply is delivered a completed line at a time.
    .EXAMPLE
        $reply = Invoke-GenAIChatTurn -UserInput $userInput -MaxHistoryTokens 12000 -OnLine { param($Text,$Color) Write-Host $Text -ForegroundColor $Color }
    .NOTES
        PowerShell 7.6+. Private (not exported). Reads/writes the session script-scope chat state.
    #>
    [Diagnostics.CodeAnalysis.SuppressMessageAttribute('PSReviewUnusedParameter', 'OnPartial', Justification = 'OnPartial IS used - invoked inside the two -OnChunk scriptblocks handed to the stream transports; the analyzer does not trace usage into those nested closures.')]
    [CmdletBinding()]
    param(
        [Parameter(Mandatory = $true)][string]$UserInput,
        [int]$MaxHistoryTokens = 0,
        [Parameter(Mandatory = $true)][scriptblock]$OnLine,
        [scriptblock]$OnPartial = $null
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
    $historyBudget = Get-GenAIHistoryBudget -Requested $MaxHistoryTokens
    $sendMessages = @(Limit-GenAIHistory -Messages $outbound -MaxApproxTokens $historyBudget)
    # Say so when the trim starts, and whenever it takes an attached file with it. The full
    # history is kept locally either way; this is only about what the model can still see. Same
    # gate as the recall notice below, for the same reason (headless output is a contract).
    # CLI providers are skipped: the claude CLI is handed the new turn only, never $sendMessages.
    if (-not ($script:genAIProvider -and $script:genAIProvider.Kind -eq 'cli')) {
        $script:genAIHistoryTrim = Get-GenAIHistoryTrimNotice -Messages $outbound -Sent $sendMessages -Budget $historyBudget -Previous $script:genAIHistoryTrim
        if ($script:genAIHistoryTrim.Text -and $script:genAITuiActive -and $script:genAITuiState) {
            Write-GenAIOutput -Text $script:genAIHistoryTrim.Text -Color 'notice-dim'
        }
    }

    # Recall runs BEFORE the system prompt is composed, and writes module state rather than taking a
    # parameter - Invoke-GenAIClaudeTurn composes its own prompt further down, and reading state means
    # both providers get recall without either call site knowing about it. The notice is gated on the
    # SAME compound condition Write-GenAIOutput itself branches on (genAITuiActive AND genAITuiState -
    # not just the former): its non-TUI fallback is `Write-Host -ForegroundColor $Color`, which throws
    # on a semantic role name like 'notice-dim' rather than a real ConsoleColor, so this gate must match
    # the sink's real contract, not just approximate it. Headless turns (TUI never entered) still
    # recall, but stay silent: a "Recalled:" line would corrupt Invoke-GenAIHeadlessChat's -OutputFormat
    # json contract.
    $lastAssistant = ''
    $priorAssistant = @(@($script:genAIChatHistory) | Where-Object { $_.role -eq 'assistant' })
    if ($priorAssistant.Count -gt 0) { $lastAssistant = [string]$priorAssistant[-1].content }
    # Snapshot before Update-GenAIRecallBlock's unconditional consume, so a failed/aborted turn can
    # requeue the SAME forced name(s) for retry (see the .DESCRIPTION note above). Called at every
    # exit that does NOT commit to history; a no-op when nothing was forced.
    $forcedSnapshot = @($script:genAIRecallForced)
    $requeueForced = { if ($forcedSnapshot.Count -gt 0) { $script:genAIRecallForced = @($forcedSnapshot) } }
    # Score $UserInput, NOT $effectiveInput: the attachment (up to 200KB) is prepended to
    # $effectiveInput, and a 200KB file yields ~470 distinct tokens - enough that nearly any fact whose
    # trigger appears anywhere in the file gets selected at full USER weight, making recall least
    # precise exactly when the prompt is already largest. The user's typed words are the intent signal;
    # an attachment is data. /recall <name> stays the escape hatch for a fact relevant to attached
    # content. (The attachment still reaches the model in the message itself - only the SCORER ignores it.)
    Update-GenAIRecallBlock -UserText $UserInput -AssistantText $lastAssistant
    if ($script:genAITuiActive -and $script:genAITuiState -and (@($script:GenAIRecalledNames).Count -gt 0)) {
        Write-GenAIOutput -Text ("  Recalled: " + (@($script:GenAIRecalledNames) -join ', ')) -Color 'notice-dim'
    }

    $systemPrompt = Get-GenAIOutboundSystemPrompt
    if (-not [string]::IsNullOrWhiteSpace($systemPrompt)) {
        $sendMessages = @(@{ role = 'system'; content = $systemPrompt }) + $sendMessages
    }
    $body = @{ model = $script:genAIActiveModel; messages = $sendMessages }
    $script:genAILastUsage = $null

    # Esc-interrupt plumbing (Task 3). Reset both flags at turn start so a stale $true from a prior
    # turn can never masquerade as this turn's interrupt (defends the mocked-transport path where the
    # transport does not reset the side channel itself). $script:genAIStreamInterrupted is the HTTP
    # transport's side channel (also set by Invoke-GenAIClaudeTurn on a cli interrupt);
    # $script:genAILastTurnInterrupted is the turn-level flag the loop reads for its dim notice.
    $script:genAILastTurnInterrupted = $false
    $script:genAIStreamInterrupted = $false
    # Only poll for Esc when a TUI is up (the reader is state-free but only meaningful with a live
    # console loop); $null disables cancellation, restoring today's byte-identical behavior.
    $stopProbe = if ($script:genAITuiState) { { Test-GenAITuiInterrupt } } else { $null }

    # CLI-kind providers (claude): stream via stream-json when enabled, else buffered - mirroring
    # the HTTP path's stream-with-fallback.
    if ($script:genAIProvider -and $script:genAIProvider.Kind -eq 'cli') {
        $aiText = $null
        if ($script:genAIStreamEnabled) {
            try {
                $script:genAIStreamState = @{ Buf = ''; InCode = $false }
                $aiText = Invoke-GenAIClaudeTurn -UserInput $effectiveInput -ShouldStop $stopProbe -OnChunk {
                    param($t)
                    $rc = ConvertTo-GenAIStreamLine -State $script:genAIStreamState -Text $t
                    $script:genAIStreamState = $rc.State
                    foreach ($l in $rc.Lines) { & $OnLine $l.Text $l.Color $l.Segments }
                    if ($OnPartial) { & $OnPartial (Get-GenAIStreamPartialLine -State $script:genAIStreamState) }
                }
                $rEnd = ConvertTo-GenAIStreamLine -State $script:genAIStreamState -Flush
                foreach ($l in $rEnd.Lines) { & $OnLine $l.Text $l.Color $l.Segments }
            } catch {
                & $OnLine '(claude streaming unavailable, using a standard request)' 'DarkGray'
                $aiText = $null
            }
        }
        # Esc interrupt (cli): Invoke-GenAIClaudeTurn signaled via the side channel and returned the
        # partial (its killed child exited non-zero WITHOUT throwing). Do NOT fall back to buffered
        # (that would silently re-issue the whole turn); keep the partial in-band.
        if ($script:genAIStreamInterrupted) {
            $result = Complete-GenAIInterruptedTurn -Outbound $outbound -Partial $aiText
            if ($null -eq $result) { & $requeueForced }
            return $result
        }
        if ($null -eq $aiText) {
            try {
                $aiText = Invoke-GenAIClaudeTurn -UserInput $effectiveInput
            } catch {
                & $OnLine ("Provider error: " + $_.Exception.Message) 'Red'
                & $requeueForced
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
                if ($OnPartial) { & $OnPartial (Get-GenAIStreamPartialLine -State $script:genAIStreamState) }
            }
            $rEnd = ConvertTo-GenAIStreamLine -State $script:genAIStreamState -Flush
            foreach ($l in $rEnd.Lines) { & $OnLine $l.Text $l.Color $l.Segments }
            $streamed = $true
        } catch {
            & $OnLine '(streaming unavailable, using a standard request)' 'DarkGray'
            $aiText = $null
        }
    }

    # Esc interrupt (http): the stream aborted cooperatively - signaled via the side channel, NOT a
    # throw, so the catch above did not fire and $streamed is $true. Keep the partial in-band; do NOT
    # fall back to buffered (that would silently re-issue the whole turn).
    if ($streamed -and $script:genAIStreamInterrupted) {
        $result = Complete-GenAIInterruptedTurn -Outbound $outbound -Partial $aiText
        if ($null -eq $result) { & $requeueForced }
        return $result
    }

    if (-not $streamed) {
        # ONE bounded retry for the failures that mean "try again shortly", not "this request is
        # wrong": 429 (the gateway throttles tokens/requests per window) and 502/503 (the upstream
        # model or the gateway itself hiccuped). /buildfeature has always waited out a 429; a plain
        # chat turn used to give up on the first one and make the human retype. The wait honours
        # Retry-After (Get-GenAIGatewayErrorHint caps it at 30s) and is announced, so a paused turn
        # never looks hung. Everything else (400/401/403/404) fails at once - waiting cannot fix it.
        # A throttled STREAM lands here too: its throw falls back to this buffered call.
        $response = $null
        $retried = $false
        while ($true) {
            try {
                $response = Invoke-GenAIRestCall -Endpoint "chat/completions" -Method "Post" -Body $body
                break
            } catch {
                $errMsg = $_.Exception.Message
                try { $hint = Get-GenAIGatewayErrorHint -ErrorRecord $_ } catch { $hint = $null }
                if ($hint) { $errMsg = $hint.Hint }
                if (-not $retried -and $hint -and ([int]$hint.Status -in @(429, 502, 503))) {
                    $retried = $true
                    $waitSeconds = if ([int]$hint.RetryAfterSeconds -gt 0) { [int]$hint.RetryAfterSeconds } else { 2 }
                    & $OnLine ("Gateway busy ($([int]$hint.Status)) - retrying once in ${waitSeconds}s...") 'DarkGray'
                    Start-Sleep -Seconds $waitSeconds
                    continue
                }
                & $OnLine ("Gateway error: " + $errMsg) 'Red'
                & $requeueForced
                return $null
            }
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
            & $requeueForced
            & $OnLine 'No usable response from the gateway.' 'Red'
            return $null
        }
    }

    if ($null -ne $aiText) {
        $script:genAIChatHistory = $outbound + @{ role = "assistant"; content = $aiText }
        $script:genAIPendingAttachment = $null
        Add-GenAISessionUsage -Usage $script:genAILastUsage
    } else {
        # Reachable when $response.choices was present but message.content was $null (the two
        # explicit-error branches above already return before here) - nothing commits, so requeue too.
        & $requeueForced
    }
    return $aiText
}

function Complete-GenAIInterruptedTurn {
    <#
    .SYNOPSIS
        Commits (or discards) a partial reply after an Esc interrupt and flags the turn for the loop.
    .DESCRIPTION
        Shared tail for both interruptible transports (http side channel + cli runProc flag) so the
        history-marker/flag/return semantics can never diverge between them. Sets
        $script:genAILastTurnInterrupted (read by the loop for its dim notice). A NON-EMPTY partial is
        committed as user + assistant(partial + a trailing '[reply interrupted by user]' marker) - the
        session usage/attachment are settled exactly as a successful turn - and the raw partial is
        returned. An EMPTY partial commits NOTHING (a clean abort leaves no dangling user message,
        matching the success-only history discipline) and returns $null.
    .PARAMETER Outbound
        The outbound message array (history + the new user turn) built by Invoke-GenAIChatTurn.
    .PARAMETER Partial
        The partial assistant text accumulated before the interrupt (may be empty).
    .NOTES
        PowerShell 7.6+. Private (not exported). Mutates session script-scope chat state.
    #>
    [CmdletBinding()]
    param(
        [object[]]$Outbound,
        [AllowEmptyString()][AllowNull()][string]$Partial
    )
    $script:genAILastTurnInterrupted = $true
    if (-not [string]::IsNullOrEmpty([string]$Partial)) {
        $marked = [string]$Partial + "`n" + '[reply interrupted by user]'
        $script:genAIChatHistory = $Outbound + @{ role = 'assistant'; content = $marked }
        $script:genAIPendingAttachment = $null
        Add-GenAISessionUsage -Usage $script:genAILastUsage
        return [string]$Partial
    }
    return $null
}
