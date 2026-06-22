function Restore-GenAIWorkspaceSnapshot {
    <# .SYNOPSIS Write a store commit's tree back into the working dir (additive). #>
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)][string]$WorkingDir,
        [Parameter(Mandatory)][string]$StorePath,
        [Parameter(Mandatory)][string]$CommitId
    )
    $commitObj = Get-GenAIGitObject -RepoPath $StorePath -Id $CommitId
    $tree = (ConvertFrom-GenAIGitCommit -Content $commitObj.Content).Tree
    foreach ($e in (Expand-GenAIGitTree -RepoPath $StorePath -TreeId $tree)) {
        $blob = Get-GenAIGitObject -RepoPath $StorePath -Id $e.Id
        $abs = Join-Path $WorkingDir ($e.Path -replace '/', '\')
        $dir = Split-Path -Path $abs -Parent
        if ($dir -and -not (Test-Path -LiteralPath $dir)) { New-Item -ItemType Directory -Path $dir -Force | Out-Null }
        [System.IO.File]::WriteAllBytes($abs, $blob.Content)
    }
}
