function Set-GenAIRole {
    <#
    .SYNOPSIS
        Shows, activates, or clears the persistent persona role (the /role command).
    .DESCRIPTION
        Bare: lists available roles (built-in Roles\ + %APPDATA%\PowerGenAI\Roles, user wins).
        With a name: activates it - the role body becomes part of the standing system prompt
        on every subsequent turn. 'none' clears. The active role is persisted with the session
        (and restored on /session switch).
    .PARAMETER CommandInput
        Role name, 'none', or empty to list.
    .EXAMPLE
        /role ops-analyst
    .NOTES
        PowerShell 7.6+. Registered as /role.
    #>
    [Diagnostics.CodeAnalysis.SuppressMessageAttribute('PSUseShouldProcessForStateChangingFunctions', '', Justification = 'Sets an in-memory session persona; no system state is changed.')]
    [CmdletBinding()]
    param([string]$CommandInput)

    $name = ([string]$CommandInput).Trim()
    if ([string]::IsNullOrWhiteSpace($name)) {
        $active = if ($script:genAIActiveRole) { $script:genAIActiveRole.Name } else { '(none)' }
        Write-Host "`nRoles (active: $active):" -ForegroundColor Yellow
        $list = @(Get-GenAIRoleList)
        if ($list.Count -eq 0) { Write-Host '  (no roles found)' -ForegroundColor Gray }
        foreach ($r in $list) {
            $mark = if ($script:genAIActiveRole -and $r.Name -eq $script:genAIActiveRole.Name) { '*' } else { ' ' }
            Write-Host (" $mark /role " + $r.Name.PadRight(16) + ' ' + $r.Description + " [$($r.Source)]") -ForegroundColor Gray
        }
        Write-Host "  /role none        clear the active role" -ForegroundColor DarkGray
        Write-Host ""
        return
    }
    if ($name -eq 'none') {
        $script:genAIActiveRole = $null
        Write-Host "`n* Role cleared.`n" -ForegroundColor Green
        return
    }
    try {
        $role = Get-GenAIRole -Name $name
    } catch {
        Write-Host "`n* $($_.Exception.Message)`n" -ForegroundColor Red
        return
    }
    $script:genAIActiveRole = @{ Name = $role.Name; System = $role.System }
    Write-Host "`n* Role active: $($role.Name) - $($role.Description)`n" -ForegroundColor Green
}

Register-GenAISlashCommand -Name 'role' -Description 'Show or set the persona role (/role ops-analyst, /role none)' -Type 'Action' -Action {
    param($CommandInput)
    Set-GenAIRole -CommandInput $CommandInput
}