function Set-GenAIContext {
    <#
    .SYNOPSIS
        Adds standing context, or with no text shows the context-window meter (the /context command).
    .DESCRIPTION
        With text, appends a system turn to $script:genAIChatHistory so subsequent AI replies take the
        given context into account (persists for the session until /clear). With NO text, prints the
        context-window meter (Get-GenAIContextMeter) as three labelled lines: history (used/budget
        tokens across the trimmed message count, plus a percent bar), standing (the base prompt +
        POWERGENAI.md + memory index + recalled facts + role), and total. Standing context is reported BESIDE the
        history budget, not inside it, because it is prepended to every outbound turn but never
        trimmed and never counted against the history budget. Read-only in that mode.

        The recalled-facts part is worth up to 6000 characters (~1500 tokens) of that standing figure,
        so it has to be named: /context visibility is what makes the standing-prompt cost of relevance
        recall acceptable in the first place. The figure necessarily reflects the MOST RECENT turn's
        recall - $script:GenAIRecalledBlock is written only by Invoke-GenAIChatTurn - so it reads 0 at
        startup, after a session switch, and after a recall-free turn, for a part that may well cost
        1500 tokens on the next turn. Read-only means read-only: recomputing it here would consume the
        one-shot /recall queue and change what the next real turn sends.
    .PARAMETER ContextDescription
        The context/instruction text to remember. Empty shows the meter instead.
    .EXAMPLE
        Set-GenAIContext -ContextDescription "I am a PowerShell developer working on an IL5 system."
    .EXAMPLE
        Set-GenAIContext
        Prints the context-window meter (how full the window is).
    .NOTES
        PowerShell 7.6+. Registered as the /context slash command.
    #>
    param ([string]$ContextDescription = '')

    if ([string]::IsNullOrWhiteSpace($ContextDescription)) {
        $standing = Get-GenAIOutboundSystemPrompt
        # The same budget the trim uses (Get-GenAIHistoryBudget is its one owner): this line used to
        # carry its own 12000 and so disagreed with any -MaxHistoryTokens the session was started with.
        $budget = Get-GenAIHistoryBudget -Requested ([int]$script:genAIHistoryBudgetOverride)
        $m = Get-GenAIContextMeter -Messages @($script:genAIChatHistory) -Budget $budget -StandingPrompt $standing
        $barWidth = 20
        $filled = [Math]::Min($barWidth, [int][Math]::Round($barWidth * $m.Percent / 100.0))
        $bar = ('#' * $filled) + ('-' * ($barWidth - $filled))
        $color = if ($m.Percent -ge 90) { 'Yellow' } else { 'Cyan' }
        Write-Host "`nContext window" -ForegroundColor Cyan
        Write-Host ("  [{0}] {1}%" -f $bar, $m.Percent) -ForegroundColor $color
        Write-Host ("  history:  ~{0} / {1} tokens across {2} message(s)" -f $m.Tokens, $m.Budget, $m.Messages) -ForegroundColor Gray
        # Name recall explicitly: it is up to 6000 chars (~1500 tokens) of this figure, and /context
        # being honest about it is the stated reason that cost was accepted. The value is last turn's
        # recall (only Invoke-GenAIChatTurn writes the block), hence the label.
        Write-Host ("  standing: ~{0} tokens (base prompt + POWERGENAI.md + memory index + last turn's recalled facts + role; never trimmed)" -f $m.StandingTokens) -ForegroundColor Gray
        Write-Host ("  total:    ~{0} tokens`n" -f $m.TotalTokens) -ForegroundColor Gray
        return
    }

    if (-not $script:genAIChatHistory) { $script:genAIChatHistory = @() }
    $script:genAIChatHistory += @{ role = "system"; content = "SYSTEM CONTEXT / MEMORY UPDATE: $ContextDescription" }
    Write-Host "`n• Context loaded into memory.`n" -ForegroundColor Cyan
}

Register-GenAISlashCommand -Name "context" -Description "Show the context-window meter, or add a note (/context I am a dev)" -Type "Action" -Action {
    param($CommandInput)
    Set-GenAIContext -ContextDescription $CommandInput
}
