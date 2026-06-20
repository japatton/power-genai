# Private/Invoke-GenAIConversationMigration.ps1
function Invoke-GenAIConversationMigration {
    <#
    .SYNOPSIS
        One-time migration of saved conversations into the session registry.
    .DESCRIPTION
        If the conversations directory (-Root, default Get-GenAIConversationPath) has *.json files,
        imports each into the session registry: the session name is the file base name run through
        ConvertTo-GenAISessionSafeName and suffixed (-2, -3, ...) on collision with an existing session;
        the record is built by ConvertTo-GenAISessionRecordFromConversation with Created/LastUsed from the
        file's mtime, WorkingDir from -WorkingDir (default the current location), and the default model.
        Corrupt/unreadable files are skipped. After the pass the source dir is renamed to a sibling
        'conversations.migrated' (a retained backup + done-marker), making the operation idempotent: a
        later run finds no conversations dir and returns 0. Never throws; does not change live session
        state. Returns the number of conversations migrated.
    .PARAMETER Root
        The conversations directory; defaults to Get-GenAIConversationPath. (-Root is for tests.)
    .PARAMETER WorkingDir
        Working directory to bind to each migrated session; defaults to the current location.
    .EXAMPLE
        $migrated = Invoke-GenAIConversationMigration -WorkingDir (Get-Location).Path
    .NOTES
        PowerShell 7.6+. Private (not exported). IO; idempotent.
    #>
    [Diagnostics.CodeAnalysis.SuppressMessageAttribute('PSUseShouldProcessForStateChangingFunctions', '', Justification = 'One-time best-effort migration of per-user data; no destructive overwrite (originals are retained under conversations.migrated).')]
    [CmdletBinding()]
    param(
        [string]$Root,
        [string]$WorkingDir
    )

    if ([string]::IsNullOrWhiteSpace($Root)) { $Root = Get-GenAIConversationPath }
    if ([string]::IsNullOrWhiteSpace($WorkingDir)) { $WorkingDir = (Get-Location).Path }
    if (-not (Test-Path -LiteralPath $Root)) { return 0 }

    $files = @(Get-ChildItem -LiteralPath $Root -Filter '*.json' -File -ErrorAction SilentlyContinue | Sort-Object Name)
    if ($files.Count -eq 0) { return 0 }

    $model = Get-GenAIDefaultModel
    $count = 0
    try {
        foreach ($f in $files) {
            try {
                $parsed = (Get-Content -LiteralPath $f.FullName -Raw -Encoding UTF8) | ConvertFrom-Json
                $base = $f.BaseName
                $name = ConvertTo-GenAISessionSafeName -Name $base
                $candidate = $name; $n = 2
                while (Import-GenAISession -Name $candidate) { $candidate = $name + '-' + $n; $n++ }
                $now = $f.LastWriteTime.ToString('o')
                $rec = ConvertTo-GenAISessionRecordFromConversation -Conversation $parsed -Name $candidate -WorkingDir $WorkingDir -Model $model -Now $now
                Save-GenAISession -Session $rec
                $count++
            } catch {
                Write-Verbose ("Skipping conversation '" + $f.Name + "': " + $_)
            }
        }
        # Done-marker + retained backup: rename the source dir to a sibling 'conversations.migrated'.
        $parent = Split-Path -Parent $Root
        $leaf = 'conversations.migrated'
        if (Test-Path -LiteralPath (Join-Path $parent $leaf)) {
            $stamp = Get-Date -Format 'yyyyMMddHHmmss'
            $leaf = 'conversations.migrated-' + $stamp
            $i = 2
            while (Test-Path -LiteralPath (Join-Path $parent $leaf)) {
                $leaf = 'conversations.migrated-' + $stamp + '-' + $i; $i++
            }
        }
        Rename-Item -LiteralPath $Root -NewName $leaf -ErrorAction Stop
    } catch {
        Write-Verbose ("Conversation migration pass error: " + $_)
    }
    return $count
}
