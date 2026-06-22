# Private/Get-GenAITuiSessionItems.ps1
function Get-GenAITuiSessionItems {
    <#
    .SYNOPSIS
        Builds the session sidebar item snapshot from the session registry.
    .DESCRIPTION
        Reads Get-GenAISessionList (sorted pinned-first, then most-recently-used) and projects each
        record into @{ Name; WorkingDir; Pinned; Active }, flagging the record whose Name matches the
        active session ($script:genAIActiveSession). The result is stored in State.SessionPanel.Items
        and rendered by Format-GenAISessionSidebar.
    .EXAMPLE
        $state.SessionPanel.Items = @(Get-GenAITuiSessionItems)
    .NOTES
        PowerShell 7.6+. Private (not exported). IO (reads the registry + active-session state).
    #>
    [CmdletBinding()]
    param()

    $activeName = if ($script:genAIActiveSession) { [string]$script:genAIActiveSession.Name } else { '' }
    $out = [System.Collections.Generic.List[hashtable]]::new()
    foreach ($s in @(Get-GenAISessionList)) {
        $out.Add(@{
            Name       = [string]$s.Name
            WorkingDir = [string]$s.WorkingDir
            Pinned     = [bool]$s.Pinned
            Active     = ([string]$s.Name -eq $activeName)
            Dirty      = (Get-GenAIGitDirtyState -RepoPath ([string]$s.WorkingDir))
        })
    }
    return $out.ToArray()
}
