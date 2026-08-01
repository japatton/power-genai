function Get-GenAIApplyContext {
    <# .SYNOPSIS Gather @path-referenced file contents + the repo tree for an /apply prompt. #>
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)][string]$WorkingDir,
        [Parameter(Mandatory)][string]$Instruction,
        [int]$MaxFileBytes = 100000,
        [int]$MaxTreeFiles = 300
    )
    $files = [System.Collections.Generic.List[object]]::new()
    $seen = [System.Collections.Generic.HashSet[string]]::new()
    foreach ($m in [regex]::Matches($Instruction, '@([^\s]+)')) {
        $rel = ($m.Groups[1].Value -replace '\\', '/').Trim()
        if (-not $seen.Add($rel)) { continue }
        $abs = Join-Path $WorkingDir (ConvertTo-GenAINativePath $rel)
        if (Test-Path -LiteralPath $abs -PathType Leaf) {
            $bytes = [System.IO.File]::ReadAllBytes($abs)
            if ($bytes.Length -le $MaxFileBytes) {
                $files.Add([pscustomobject]@{ Path = $rel; Content = [System.Text.Encoding]::UTF8.GetString($bytes) })
            }
        }
    }
    $tree = @(Get-GenAIGitWorkingFile -RepoPath $WorkingDir)
    if ($tree.Count -gt $MaxTreeFiles) { $tree = $tree[0..($MaxTreeFiles - 1)] }
    return @{ TreePaths = $tree; Files = $files.ToArray() }
}

function Build-GenAIApplyMessages {
    <# .SYNOPSIS Compose the system+user messages for an /apply generation call. #>
    [CmdletBinding()]
    param([Parameter(Mandatory)][string]$Instruction, [Parameter(Mandatory)][hashtable]$Context)
    $sys = 'You edit files in a software project. Return ONLY a JSON object of the form ' +
        '{"files":[{"path":"<repo-relative, forward slashes>","content":"<the COMPLETE new file>"}]} ' +
        'containing every file to create or modify. No prose, no markdown fences. Never use absolute paths or "..".'
    $sb = [System.Text.StringBuilder]::new()
    [void]$sb.AppendLine("Instruction: $Instruction")
    [void]$sb.AppendLine('')
    [void]$sb.AppendLine('Repo files:')
    [void]$sb.AppendLine((@($Context.TreePaths) -join "`n"))
    foreach ($f in @($Context.Files)) {
        [void]$sb.AppendLine('')
        [void]$sb.AppendLine("--- $($f.Path) ---")
        [void]$sb.AppendLine([string]$f.Content)
    }
    return @(
        @{ role = 'system'; content = $sys }
        @{ role = 'user'; content = $sb.ToString() }
    )
}
