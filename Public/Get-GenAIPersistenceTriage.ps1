function Get-GenAIPersistenceTriage {
    <#
    .SYNOPSIS
        Collects common autostart/persistence entries and builds an AI triage prompt (the /triage-persistence command).
    .DESCRIPTION
        Read-only collection of Run / RunOnce registry keys (HKLM + HKCU) and the per-user and common
        Startup folders. Builds a triage prompt with ConvertTo-GenAITriagePrompt and returns it; as a
        'Prompt' command the REPL sends it to the AI and streams the analysis.
    .PARAMETER CommandInput
        Unused (accepts the slash-command argument for signature compatibility).
    .EXAMPLE
        /triage-persistence
    .NOTES
        Windows PowerShell 5.1. Registered as /triage-persistence (Type 'Prompt'). Read-only collection.
    #>
    [CmdletBinding()]
    param([string]$CommandInput)

    Write-Host "Collecting autostart / persistence entries..." -ForegroundColor DarkGray
    $rows = @()

    $runKeys = @(
        'HKLM:\Software\Microsoft\Windows\CurrentVersion\Run',
        'HKLM:\Software\Microsoft\Windows\CurrentVersion\RunOnce',
        'HKCU:\Software\Microsoft\Windows\CurrentVersion\Run',
        'HKCU:\Software\Microsoft\Windows\CurrentVersion\RunOnce'
    )
    foreach ($k in $runKeys) {
        if (Test-Path -LiteralPath $k) {
            $props = Get-ItemProperty -LiteralPath $k -ErrorAction SilentlyContinue
            foreach ($prop in $props.PSObject.Properties) {
                if ($prop.Name -notlike 'PS*') {
                    $rows += [pscustomobject]@{ Location = $k; Name = $prop.Name; Command = [string]$prop.Value }
                }
            }
        }
    }

    foreach ($d in @([Environment]::GetFolderPath('Startup'), [Environment]::GetFolderPath('CommonStartup'))) {
        if ($d -and (Test-Path -LiteralPath $d)) {
            Get-ChildItem -LiteralPath $d -File -ErrorAction SilentlyContinue | ForEach-Object {
                $rows += [pscustomobject]@{ Location = $d; Name = $_.Name; Command = $_.FullName }
            }
        }
    }

    $instruction = 'You are a Windows persistence-hunting analyst. Review these autostart entries (Run/RunOnce keys and Startup folders) and flag likely persistence mechanisms: entries launching scripts (ps1/vbs/bat/js), executables from TEMP / AppData / user-profile paths, encoded or obfuscated commands, and anything that does not look like legitimate vendor software. For each flagged entry give its Location and Name, the concern, and a next step. A clean list is a valid finding.'
    if (-not [string]::IsNullOrWhiteSpace($CommandInput)) { $instruction += " Focus especially on: $CommandInput" }
    return ConvertTo-GenAITriagePrompt -Title 'Autostart / persistence entries' -Instruction $instruction -Rows @($rows)
}

Register-GenAISlashCommand -Name 'triage-persistence' -Description 'Collect autostart (Run keys + Startup) entries and have the AI assess persistence risk' -Type 'Prompt' -Action {
    param($CommandInput)
    Get-GenAIPersistenceTriage -CommandInput $CommandInput
}
