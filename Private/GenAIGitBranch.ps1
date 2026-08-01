function Get-GenAIGitBranch {
    <# .SYNOPSIS List local branches (@{ Name; Id; IsCurrent }) from refs/heads + packed-refs. #>
    [CmdletBinding()]
    param([Parameter(Mandatory)][string]$RepoPath)
    $head = Get-GenAIGitHead -RepoPath $RepoPath
    $current = if ($head.Symbolic) { $head.Ref -replace '^refs/heads/', '' } else { $null }
    $result = [System.Collections.Generic.List[object]]::new()
    $headsDir = Join-Path $RepoPath '.git\refs\heads'
    if (Test-Path -LiteralPath $headsDir) {
        foreach ($f in (Get-ChildItem -LiteralPath $headsDir -File -Recurse)) {
            $name = ($f.FullName.Substring($headsDir.Length + 1) -replace '\\', '/')
            $result.Add([pscustomobject]@{ Name = $name; Id = (Get-Content -LiteralPath $f.FullName -Raw).Trim(); IsCurrent = ($name -eq $current) })
        }
    }
    $packed = Join-Path $RepoPath '.git\packed-refs'
    if (Test-Path -LiteralPath $packed) {
        foreach ($line in (Get-Content -LiteralPath $packed)) {
            if ($line.StartsWith('#') -or $line.StartsWith('^') -or -not $line.Trim()) { continue }
            $sp = $line.IndexOf(' ')
            if ($sp -lt 0) { continue }
            $ref = $line.Substring($sp + 1).Trim()
            if ($ref.StartsWith('refs/heads/')) {
                $name = $ref.Substring(11)
                if (-not ($result | Where-Object { $_.Name -eq $name })) {
                    $result.Add([pscustomobject]@{ Name = $name; Id = $line.Substring(0, $sp); IsCurrent = ($name -eq $current) })
                }
            }
        }
    }
    return @($result | Sort-Object Name)
}

function New-GenAIGitBranch {
    <# .SYNOPSIS Create a branch ref pointing at StartId (defaults to HEAD). #>
    [CmdletBinding()]
    param([Parameter(Mandatory)][string]$RepoPath, [Parameter(Mandatory)][string]$Name, [string]$StartId)
    if (-not $StartId) { $StartId = (Get-GenAIGitHead -RepoPath $RepoPath).Id }
    if (-not $StartId) { throw "Cannot create branch '$Name': no commit to point at." }
    $file = Join-Path $RepoPath (Join-Path '.git' (Join-Path 'refs' (Join-Path 'heads' (ConvertTo-GenAINativePath $Name))))
    if (Test-Path -LiteralPath $file) { throw "Branch '$Name' already exists." }
    Set-GenAIGitRef -RepoPath $RepoPath -Name "refs/heads/$Name" -Id $StartId
}

function Remove-GenAIGitBranch {
    <# .SYNOPSIS Delete a local branch ref (refuses the current branch). #>
    [CmdletBinding()]
    param([Parameter(Mandatory)][string]$RepoPath, [Parameter(Mandatory)][string]$Name)
    $head = Get-GenAIGitHead -RepoPath $RepoPath
    if ($head.Symbolic -and $head.Ref -eq "refs/heads/$Name") { throw "Cannot delete the current branch '$Name'." }
    $file = Join-Path $RepoPath (Join-Path '.git' (Join-Path 'refs' (Join-Path 'heads' (ConvertTo-GenAINativePath $Name))))
    if (-not (Test-Path -LiteralPath $file)) { throw "Branch '$Name' not found." }
    Remove-Item -LiteralPath $file -Force
}
