# Private/Import-GenAITheme.ps1
function Import-GenAITheme {
    <#
    .SYNOPSIS
        Populates $script:GenAIThemes with built-in themes plus user theme files.
    .DESCRIPTION
        Loads Get-GenAIThemeRegistry, then merges any *.json under -UserPath (default
        %APPDATA%\PowerGenAI\Themes) via ConvertFrom-GenAIThemeFile (a user theme overrides/adds by
        name). Tolerates a missing directory. Re-runnable (called at module load and by /reload).
    .PARAMETER UserPath
        Directory of user theme files. Defaults to %APPDATA%\PowerGenAI\Themes.
    .EXAMPLE
        Import-GenAITheme
    .NOTES
        PowerShell 7.6+. Private (not exported). Reads the themes directory.
    #>
    [Diagnostics.CodeAnalysis.SuppressMessageAttribute('PSUseShouldProcessForStateChangingFunctions', '', Justification = 'Populates the in-memory theme table; no system state changes.')]
    [CmdletBinding()]
    param([string]$UserPath)

    if ([string]::IsNullOrWhiteSpace($UserPath)) {
        $base = $env:APPDATA; if ([string]::IsNullOrWhiteSpace($base)) { $base = $env:USERPROFILE }
        $UserPath = Join-Path $base 'PowerGenAI\Themes'
    }
    $themes = @{}
    foreach ($kv in (Get-GenAIThemeRegistry).GetEnumerator()) { $themes[$kv.Key] = $kv.Value }
    if (Test-Path -LiteralPath $UserPath) {
        foreach ($f in @(Get-ChildItem -LiteralPath $UserPath -Filter '*.json' -File -ErrorAction SilentlyContinue)) {
            $t = ConvertFrom-GenAIThemeFile -Path $f.FullName
            if ($t -and $t.Name) { $themes[[string]$t.Name] = $t }
        }
    }
    $script:GenAIThemes = $themes
}
