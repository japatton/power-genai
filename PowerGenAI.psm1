<#
.SYNOPSIS
    PowerGenAI module loader.
.DESCRIPTION
    Initializes the in-memory slash-command registry ($script:GenAISlashCommands), dot-sources all
    Private then Public *.ps1 files (each Public file registers its own slash command on load),
    registers the built-in /clear command, and exports the Public functions. Imported via the
    PowerGenAI.psd1 manifest.
.NOTES
    PowerShell 7.6+. Talks to the DoD genai.mil OpenAI-compatible gateway. See README.md.
#>

# Initialize the global command registry
$script:GenAISlashCommands = @{}
# Initialize the skills table (name -> parsed SKILL.md), populated by Import-GenAISkill below.
$script:GenAISkills = @{}

# Load Private Functions First (Includes the Registrar)
$private = Get-ChildItem -Path "$PSScriptRoot\Private\*.ps1"
foreach ($file in $private) { . $file.FullName }

# Load Public Functions (Which will register their own slash commands)
$public  = Get-ChildItem -Path "$PSScriptRoot\Public\*.ps1"
foreach ($file in $public) { . $file.FullName }

# Register built-in session commands
Register-GenAISlashCommand -Name "clear" -Description "Wipe current conversation memory" -Type "Action" -Action {
    $script:genAIChatHistory = @()
    $script:genAIClaudeSessionId = $null
    Write-Host "`n• History cleared.`n" -ForegroundColor Yellow
}

# Discover and register SKILL.md skill packs (built-in Skills\ + per-user %APPDATA%\PowerGenAI\Skills\).
Import-GenAISkill -BuiltinPath (Join-Path $PSScriptRoot 'Skills')

# Discover built-in + user themes (%APPDATA%\PowerGenAI\Themes).
Import-GenAITheme

# Load the markdown memory store (index rides into the standing prompt; see Get-GenAISystemPrompt).
$script:GenAIMemory = @()
$script:GenAIMemoryIndex = ''
Import-GenAIMemoryStore

# Per-turn relevance recall (computed by Update-GenAIRecallBlock; see Get-GenAISystemPrompt part 3).
$script:GenAIRecalledBlock = ''
$script:GenAIRecalledNames = @()
$script:genAIRecallForced = @()

Export-ModuleMember -Function $public.BaseName
