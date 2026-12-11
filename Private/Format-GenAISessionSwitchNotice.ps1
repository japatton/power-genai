function Format-GenAISessionSwitchNotice {
    <#
    .SYNOPSIS
        Builds the /session switch confirmation line(s) as text+color pairs (shared by command + TUI).
    .DESCRIPTION
        Returns an ARRAY of @{ Text; Color } notice rows for a freshly activated session so BOTH the
        /session switch command (Write-Host per pair) and the TUI SwitchSession effect (Add-GenAITuiLine
        per pair) render the SAME confirmation - the model/provider[/role] settings delta AND the
        missing-working-dir warning. Line 1 is always the switched confirmation
        ("<bullet> Switched to session '<name>' (<dir>) - model <m>, provider <p>[, role <r>]") using the
        same 'stark' empty-provider fallback and optional-role composition the command has always used.
        Line 2 is present ONLY when WorkingDir is blank or does not exist (the missing-dir warning).
        Text carries no leading/trailing newlines - each sink wraps as it needs (the command re-adds the
        surrounding blank lines; the TUI adds a discrete line). Colors are ConsoleColor names (Cyan/Yellow)
        so the command's -ForegroundColor stays byte-identical and the TUI recovers them the same way it
        recovers captured Write-Host colors. The bullet is [char]0x2022 (keeping this new file pure ASCII;
        the emitted codepoint is identical to the literal the neighbouring messages carry). Read-only: a
        single Test-Path probe classifies the working dir; no state is changed.
    .PARAMETER Session
        The freshly activated session record (@{ Name; WorkingDir; Model; Provider; Role; ... }).
    .EXAMPLE
        foreach ($n in @(Format-GenAISessionSwitchNotice -Session $rec)) { Write-Host $n.Text -ForegroundColor $n.Color }
    .NOTES
        PowerShell 7.6+. Private (not exported). Read-only (a working-dir Test-Path probe only).
    #>
    [CmdletBinding()]
    param([Parameter(Mandatory = $true)][hashtable]$Session)

    $bullet = [char]0x2022
    $provDisp = if ([string]::IsNullOrWhiteSpace([string]$Session.Provider)) { (Get-GenAIDefaultProvider).Name } else { [string]$Session.Provider }
    $delta = " - model " + [string]$Session.Model + ", provider " + $provDisp
    if (-not [string]::IsNullOrWhiteSpace([string]$Session.Role)) { $delta += ", role " + [string]$Session.Role }
    $dir = [string]$Session.WorkingDir
    $notice = @(@{ Text = ($bullet + " Switched to session '" + [string]$Session.Name + "' (" + $dir + ")" + $delta); Color = 'Cyan' })
    if ([string]::IsNullOrWhiteSpace($dir) -or -not (Test-Path -LiteralPath $dir)) {
        $notice += @{ Text = ($bullet + " Working dir '" + $dir + "' is missing - ! and /run and /apply will fail there."); Color = 'Yellow' }
    }
    return $notice
}
