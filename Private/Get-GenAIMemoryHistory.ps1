function Get-GenAIMemoryHistory {
    <#
    .SYNOPSIS
        Recent commits in the memory store, newest first.
    .DESCRIPTION
        A thin display-shaping wrapper over Get-GenAIGitLog: short sha, date, and the SUBJECT (first
        line) of each commit. Returns an empty array when the store has no repo yet, so a caller can
        render "no history" without special-casing a missing directory. Backs /memory history.

        NEVER throws - a listing is informational, and a broken repo must not take out /memory.
    .PARAMETER Max
        Maximum commits to return; 0 (default) means all.
    .PARAMETER Root
        Override for the memory store base dir (tests pass a TestDrive path).
    .EXAMPLE
        Get-GenAIMemoryHistory -Max 10
    .NOTES
        PowerShell 7.6+. Private (not exported). Never throws.
    #>
    [CmdletBinding()]
    [OutputType([object[]])]
    param(
        [int]$Max = 0,
        [string]$Root
    )
    try {
        $repo = Get-GenAIMemoryPath -Scope root -Root $Root
        if (-not (Test-Path -LiteralPath (Join-Path $repo '.git'))) { return @() }
        return @(Get-GenAIGitLog -RepoPath $repo -Max $Max | ForEach-Object {
            [pscustomobject]@{
                Id      = [string]$_.Id
                Short   = ([string]$_.Id).Substring(0, 7)
                Date    = $_.Date
                Subject = (([string]$_.Message) -split "`n")[0].Trim()
            }
        })
    } catch {
        return @()
    }
}
