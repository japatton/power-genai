function ConvertTo-GenAISessionRecordFromConversation {
    <#
    .SYNOPSIS
        Converts a parsed saved conversation into a session record (for one-time migration).
    .DESCRIPTION
        Pure. Accepts either the wrapper shape (@{ messages = @(...); role = '<name>' }) or a legacy
        bare array of @{ role; content }. Normalizes the messages (keeping only entries with a role and
        non-null content as @{ role = [string]; content = [string] }), extracts the saved role name when
        present, and builds a New-GenAISessionRecord-shaped hashtable with Messages populated and
        Created/LastUsed set from -Now (the caller passes the source file's mtime, so this stays pure).
    .PARAMETER Conversation
        The parsed JSON (from ConvertFrom-Json): wrapper object or bare array.
    .PARAMETER Name
        The session name to assign.
    .PARAMETER WorkingDir
        The working directory to bind (conversations have none; callers pass the launch cwd).
    .PARAMETER Model
        Model id for the record.
    .PARAMETER Now
        ISO-8601 timestamp for Created/LastUsed (the source file's mtime).
    .EXAMPLE
        ConvertTo-GenAISessionRecordFromConversation -Conversation $c -Name 'acme' -WorkingDir 'C:\w' -Model 'm' -Now '2026-06-01T00:00:00'
    .NOTES
        PowerShell 7.6+. Private (not exported). Pure.
    #>
    [CmdletBinding()]
    param(
        [Parameter(Mandatory = $true)]$Conversation,
        [Parameter(Mandatory = $true)][string]$Name,
        [Parameter(Mandatory = $true)][string]$WorkingDir,
        [string]$Model = '',
        [Parameter(Mandatory = $true)][string]$Now
    )

    $arr = @($Conversation)
    $role = ''
    # Wrapper shape: a single object exposing a 'messages' member.
    if ($arr.Count -eq 1 -and $arr[0] -and ($null -ne $arr[0].messages)) {
        $role = [string]$arr[0].role
        $arr = @($arr[0].messages)
    }
    $msgs = @()
    foreach ($m in $arr) {
        if ($m -and $m.role -and ($null -ne $m.content)) {
            $msgs += @{ role = [string]$m.role; content = [string]$m.content }
        }
    }
    $rec = New-GenAISessionRecord -Name $Name -WorkingDir $WorkingDir -Model $Model -Role $role -Now $Now
    $rec.Messages = $msgs
    return $rec
}
