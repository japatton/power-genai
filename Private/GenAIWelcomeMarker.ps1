function Get-GenAIWelcomeMarkerPath {
    <# .SYNOPSIS Path to the first-run marker (%APPDATA%\PowerGenAI\.welcomed, or under -Root for tests). #>
    [CmdletBinding()]
    param([string]$Root)
    $base = if (-not [string]::IsNullOrWhiteSpace($Root)) { $Root } else {
        $b = $env:APPDATA
        if ([string]::IsNullOrWhiteSpace($b)) { $b = $env:USERPROFILE }
        if ([string]::IsNullOrWhiteSpace($b)) { $b = $env:TEMP }
        Join-Path $b 'PowerGenAI'
    }
    return (Join-Path $base '.welcomed')
}

function Test-GenAIFirstRun {
    <# .SYNOPSIS True on first launch: the marker is absent AND POWERGENAI_NO_WELCOME is unset. #>
    [CmdletBinding()]
    param([string]$Root)
    if (-not [string]::IsNullOrWhiteSpace($env:POWERGENAI_NO_WELCOME)) { return $false }
    return (-not (Test-Path -LiteralPath (Get-GenAIWelcomeMarkerPath -Root $Root)))
}

function Set-GenAIWelcomeMarker {
    <# .SYNOPSIS Writes the first-run marker (idempotent; creates the dir). #>
    [CmdletBinding()]
    param([string]$Root)
    $path = Get-GenAIWelcomeMarkerPath -Root $Root
    $dir = Split-Path -Parent $path
    if (-not (Test-Path -LiteralPath $dir)) { New-Item -ItemType Directory -Path $dir -Force | Out-Null }
    Set-Content -LiteralPath $path -Value ((Get-Date).ToUniversalTime().ToString('o')) -Encoding utf8
}
