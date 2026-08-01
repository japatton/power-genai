function Save-GenAIWorkspaceSnapshot {
    <# .SYNOPSIS Snapshot the working dir's non-ignored files into the store as a commit; return its id. #>
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)][string]$WorkingDir,
        [Parameter(Mandatory)][string]$StorePath,
        [string]$Message = 'checkpoint',
        [AllowEmptyCollection()][string[]]$Files
    )
    if (-not (Test-Path -LiteralPath (Join-Path $StorePath '.git\HEAD'))) {
        if (-not (Test-Path -LiteralPath $StorePath)) { New-Item -ItemType Directory -Path $StorePath -Force | Out-Null }
        Initialize-GenAIGitRepo -RepoPath $StorePath
    }
    $entries = [System.Collections.Generic.List[object]]::new()
    $fileList = if ($PSBoundParameters.ContainsKey('Files')) { $Files } else { @(Get-GenAIGitWorkingFile -RepoPath $WorkingDir) }
    foreach ($rel in $fileList) {
        $bytes = [System.IO.File]::ReadAllBytes((Join-Path $WorkingDir (ConvertTo-GenAINativePath $rel)))
        $id = Write-GenAIGitObject -RepoPath $StorePath -Type 'blob' -Content $bytes
        $entries.Add([pscustomobject]@{ Path = $rel; Mode = '100644'; Id = $id; Size = $bytes.Length })
    }
    Write-GenAIGitIndex -RepoPath $StorePath -Entries @($entries)
    return (New-GenAIGitCommit -RepoPath $StorePath -Message $Message -Name 'PowerGenAI' -Email 'powergenai@localhost')
}
