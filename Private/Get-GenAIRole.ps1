function Get-GenAIRolePath {
    <#
    .SYNOPSIS
        Returns the built-in and user role directories.
    .EXAMPLE
        $dirs = Get-GenAIRolePath
    .NOTES
        PowerShell 7.6+. Private (not exported).
    #>
    [CmdletBinding()]
    param()
    $module = Get-Module PowerGenAI
    $builtin = if ($module) { Join-Path $module.ModuleBase 'Roles' } else { $null }
    return @{
        Builtin = $builtin
        User = (Join-Path $env:APPDATA 'PowerGenAI\Roles')
    }
}

function Get-GenAIRole {
    <#
    .SYNOPSIS
        Finds and parses a role file: optional frontmatter description + a system-prompt body.
    .DESCRIPTION
        Looks in the user dir first (user overrides built-ins), then the built-in Roles\ dir.
        Frontmatter is an optional leading '---' block carrying 'description:'; everything
        after it (or the whole file) is the system prompt.
    .PARAMETER Name
        Role name (the file stem).
    .PARAMETER BuiltinDir
        Override for tests; defaults to the module's Roles\.
    .PARAMETER UserDir
        Override for tests; defaults to %APPDATA%\PowerGenAI\Roles.
    .EXAMPLE
        $role = Get-GenAIRole -Name 'ops-analyst'
    .NOTES
        PowerShell 7.6+. Private (not exported).
    #>
    [CmdletBinding()]
    param(
        [Parameter(Mandatory = $true)][string]$Name,
        [string]$BuiltinDir,
        [string]$UserDir
    )

    $dirs = Get-GenAIRolePath
    if (-not $BuiltinDir) { $BuiltinDir = $dirs.Builtin }
    if (-not $UserDir) { $UserDir = $dirs.User }

    $file = $null
    foreach ($dir in @($UserDir, $BuiltinDir)) {
        if ($dir -and (Test-Path (Join-Path $dir ($Name + '.md')))) {
            $file = Join-Path $dir ($Name + '.md')
            break
        }
    }
    if (-not $file) {
        throw "Role '$Name' not found. List roles with /role; add your own as $UserDir\$Name.md."
    }

    $raw = [string](Get-Content -Path $file -Raw)
    if ([string]::IsNullOrWhiteSpace($raw)) {
        return @{ Name = $Name; Description = '(empty role file)'; System = '' }
    }
    $description = ''
    $body = $raw
    if ($raw -match '(?s)^\s*---\s*\r?\n(.*?)\r?\n---\s*\r?\n(.*)$') {
        $front = $Matches[1]
        $body = $Matches[2]
        if ($front -match '(?m)^\s*description\s*:\s*(.+)$') { $description = $Matches[1].Trim() }
    }
    return @{ Name = $Name; Description = $description; System = $body.Trim() }
}

function Get-GenAIRoleList {
    <#
    .SYNOPSIS
        Lists available roles (merged built-in + user; user wins on collisions).
    .PARAMETER BuiltinDir
        Override for tests.
    .PARAMETER UserDir
        Override for tests.
    .EXAMPLE
        Get-GenAIRoleList | Format-Table
    .NOTES
        PowerShell 7.6+. Private (not exported).
    #>
    [CmdletBinding()]
    param(
        [string]$BuiltinDir,
        [string]$UserDir
    )

    $dirs = Get-GenAIRolePath
    if (-not $BuiltinDir) { $BuiltinDir = $dirs.Builtin }
    if (-not $UserDir) { $UserDir = $dirs.User }

    $byName = @{}
    foreach ($entry in @(@{ Dir = $BuiltinDir; Source = 'builtin' }, @{ Dir = $UserDir; Source = 'user' })) {
        if ($entry.Dir -and (Test-Path $entry.Dir)) {
            foreach ($f in (Get-ChildItem -Path $entry.Dir -Filter '*.md' -File)) {
                $name = $f.BaseName
                $parsed = Get-GenAIRole -Name $name -BuiltinDir $BuiltinDir -UserDir $UserDir
                $byName[$name] = @{ Name = $name; Description = $parsed.Description; Source = $entry.Source }
            }
        }
    }
    return @($byName.Values | Sort-Object { $_.Name })
}
