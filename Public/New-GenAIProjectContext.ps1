function Get-GenAIInitTemplate {
    <#
    .SYNOPSIS
        Returns the starter template for a POWERGENAI.md standing-instructions file.
    .DESCRIPTION
        A pure helper (no I/O, no side effects) that returns the Markdown body used by
        New-GenAIProjectContext when scaffolding a POWERGENAI.md file. Factored out so the
        template can be unit-tested independently of the file write. The content is a
        commented starter: project overview, conventions, "always know" notes, and a reminder
        that the file is read at startup. It contains no secrets and no machine-specific paths.
    .EXAMPLE
        $text = Get-GenAIInitTemplate
    .NOTES
        PowerShell 7.6+. Private helper used by /init; returns a [string].
    #>
    [CmdletBinding()]
    param()

    $template = @'
# POWERGENAI.md

<!--
This file holds your standing instructions for PowerGenAI. It is read at startup
from the directory PowerGenAI is launched in, and its contents are added as
persistent project context for the assistant. Edit the sections below to describe
this project; delete what you do not need. Do NOT put secrets or credentials here.
-->

## Project overview

<!-- One or two sentences: what this project is and what you mainly use the assistant for. -->

## Conventions

<!--
- Coding style, naming, and formatting rules the assistant should follow.
- Preferred tools, frameworks, or commands for this repo.
- Anything the assistant should avoid doing.
-->

## Things the assistant should always know

<!--
- Domain terms, abbreviations, or system names specific to this project.
- Standing constraints (target platform, supported versions, review gates).
- Where key files or docs live (relative paths only).
-->

<!-- Note: this file is read once at startup. Restart PowerGenAI to pick up edits. -->
'@

    return [string]$template
}

function New-GenAIProjectContext {
    <#
    .SYNOPSIS
        Scaffolds a POWERGENAI.md standing-instructions file in the current directory (the /init command).
    .DESCRIPTION
        Writes a starter POWERGENAI.md into the current working directory so PowerGenAI can load
        per-directory project context on the next launch. Analogous to Claude Code's /init. The
        command is safe by design: if POWERGENAI.md already exists it prints a warning and returns
        without overwriting. The template body comes from the pure helper Get-GenAIInitTemplate.
    .PARAMETER CommandInput
        Ignored. Present so the function matches the slash-command calling convention.
    .EXAMPLE
        /init
    .NOTES
        PowerShell 7.6+. Registered as /init (Type 'Action'). Never overwrites an existing file.
    #>
    [Diagnostics.CodeAnalysis.SuppressMessageAttribute('PSUseShouldProcessForStateChangingFunctions', '', Justification = 'Writes a single scaffold file in the cwd; refuses to overwrite an existing file.')]
    [Diagnostics.CodeAnalysis.SuppressMessageAttribute('PSReviewUnusedParameter', 'CommandInput', Justification = 'Slash-command contract: the dispatcher always passes the argument text, even to a command that takes none.')]
    [CmdletBinding()]
    param([string]$CommandInput)

    $target = Join-Path -Path (Get-Location) -ChildPath 'POWERGENAI.md'

    if (Test-Path -LiteralPath $target) {
        Write-Host ("• POWERGENAI.md already exists at " + $target + " — not overwriting.") -ForegroundColor Yellow
        return
    }

    $content = Get-GenAIInitTemplate
    Set-Content -LiteralPath $target -Value $content -Encoding UTF8

    Write-Host ("• Created POWERGENAI.md at " + $target + ".") -ForegroundColor Green
    Write-Host "  It loads on the next launch from this directory." -ForegroundColor DarkGray
}

Register-GenAISlashCommand -Name 'init' -Description 'Scaffold a POWERGENAI.md standing-instructions file in the current directory' -Type 'Action' -Action {
    param($CommandInput)
    New-GenAIProjectContext -CommandInput $CommandInput
}
