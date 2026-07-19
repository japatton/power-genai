function Write-GenAIApplyChangeSet {
    <# .SYNOPSIS Write an apply change-set under the working dir (path-safe); return written paths. #>
    [CmdletBinding()]
    param([Parameter(Mandatory)][string]$WorkingDir, [Parameter(Mandatory)][object[]]$Changes)
    $root = ([System.IO.Path]::GetFullPath($WorkingDir)).TrimEnd('\', '/') + [System.IO.Path]::DirectorySeparatorChar
    $written = [System.Collections.Generic.List[string]]::new()
    foreach ($c in $Changes) {
        $abs = [System.IO.Path]::GetFullPath((Join-Path $WorkingDir ([string]$c.Path)))
        if (-not $abs.StartsWith($root, [System.StringComparison]::OrdinalIgnoreCase)) {
            throw "Refusing to write outside the working dir: '$($c.Path)'."
        }
        $dir = Split-Path -Path $abs -Parent
        if ($dir -and -not (Test-Path -LiteralPath $dir)) { New-Item -ItemType Directory -Path $dir -Force | Out-Null }
        [System.IO.File]::WriteAllText($abs, [string]$c.Content)
        $written.Add([string]$c.Path)
    }
    return $written.ToArray()
}
