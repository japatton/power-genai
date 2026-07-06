function Format-GenAIWelcomeText {
    <#
    .SYNOPSIS
        Renders the condensed first-run capability overview from the /help taxonomy (pure).
    .DESCRIPTION
        A short welcome header, one bullet per category (Title + Blurb - NOT a per-command dump), and a
        'try this' footer. Drives the first-run overview and the /welcome command. Pure.
    .PARAMETER Categories
        The taxonomy from Get-GenAIHelpCategories.
    .NOTES
        PowerShell 7.6+. Private (not exported). Pure. Returns @([{ Text; Color }]).
    #>
    [CmdletBinding()]
    param([Parameter(Mandatory = $true)]$Categories)

    $mid = [char]0x00B7   # middle dot
    $bul = [char]0x2022   # bullet
    $rows = [System.Collections.Generic.List[hashtable]]::new()
    $rows.Add(@{ Text = ' Welcome to PowerGenAI - a Claude-Code-style CLI for api.genai.mil.'; Color = 'heading' })
    $rows.Add(@{ Text = ' What it can do:'; Color = 'notice-dim' })
    foreach ($cat in @($Categories)) {
        $rows.Add(@{ Text = ('  ' + $bul + ' ' + ([string]$cat.Title).PadRight(22) + ' ' + [string]$cat.Blurb); Color = 'text' })
    }
    $rows.Add(@{ Text = (' Try: a message to chat ' + $mid + ' /task new <name> ' + $mid + ' /git status ' + $mid + ' /help for the full list'); Color = 'notice-info' })
    return $rows.ToArray()
}
