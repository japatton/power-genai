function Save-GenAIInputHistory {
    <#
    .SYNOPSIS
        Writes the most recent REPL input history (up to Max entries) to a file.
    .DESCRIPTION
        Persists the last Max non-blank entries of History to Path (UTF-8), creating the parent
        directory if needed. Overwrites the file so it stays bounded.
    .PARAMETER Path
        Destination history file (see Get-GenAIHistoryPath).
    .PARAMETER History
        The input-line history (oldest first).
    .PARAMETER Max
        Maximum number of most-recent entries to keep (default 500).
    .NOTES
        PowerShell 7.6+. Private (not exported).
    #>
    [CmdletBinding()]
    param([string]$Path, [string[]]$History = @(), [int]$Max = 500)

    if ([string]::IsNullOrWhiteSpace($Path)) { return }

    $dir = Split-Path -Parent $Path
    if ($dir -and -not (Test-Path -LiteralPath $dir)) {
        New-Item -ItemType Directory -Path $dir -Force | Out-Null
    }

    $toWrite = @($History | Where-Object { -not [string]::IsNullOrWhiteSpace($_) })
    if ($toWrite.Count -gt $Max) { $toWrite = $toWrite[($toWrite.Count - $Max)..($toWrite.Count - 1)] }

    # The file holds one entry per line, so a multi-line entry stores each of its line breaks as
    # U+2424 (SYMBOL FOR NEWLINE); Import-GenAIInputHistory turns it back.
    $toWrite = @($toWrite | ForEach-Object { ([string]$_).Replace("`r`n", "`n").Replace("`r", "`n").Replace("`n", [string][char]0x2424) })

    Set-Content -LiteralPath $Path -Value $toWrite -Encoding UTF8
}
