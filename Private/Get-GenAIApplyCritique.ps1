function Get-GenAIApplyCritique {
    <# .SYNOPSIS Advisory, static (never-run) fast-model review of an /apply change-set; '' on failure. #>
    [CmdletBinding()]
    param([Parameter(Mandatory)][object[]]$Changes, [string]$Model)
    try {
        if (-not $Model) { $Model = Get-GenAIFastModel }
        $body = (@($Changes) | ForEach-Object { "File: $($_.Path)`n$($_.Content)" }) -join "`n`n"
        $msgs = @(
            @{ role = 'system'; content = 'Briefly review this proposed code change for obvious bugs or risks. Static review only - do NOT run it. 2-4 sentences; if it looks fine, say so.' }
            @{ role = 'user'; content = $body }
        )
        return ([string](Invoke-GenAIBuildCall -Messages $msgs -Model $Model -Temperature 0.2 -MaxTokens 300)).Trim()
    } catch { return '' }
}
