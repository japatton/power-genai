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
    $root = ([System.IO.Path]::GetFullPath($WorkingDir)).TrimEnd('\', '/') + [System.IO.Path]::DirectorySeparatorChar
    foreach ($e in (Expand-GenAIGitTree -RepoPath $StorePath -TreeId $tree)) {
        $abs = [System.IO.Path]::GetFullPath((Join-Path $WorkingDir ([string]$e.Path)))
        if (-not $abs.StartsWith($root, [System.StringComparison]::OrdinalIgnoreCase)) { continue }
        $blob = Get-GenAIGitObject -RepoPath $StorePath -Id $e.Id
        $dir = Split-Path -Path $abs -Parent
        if ($dir -and -not (Test-Path -LiteralPath $dir)) { New-Item -ItemType Directory -Path $dir -Force | Out-Null }
        [System.IO.File]::WriteAllBytes($abs, $blob.Content)
    }
}
