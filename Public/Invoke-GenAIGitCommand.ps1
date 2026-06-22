function Invoke-GenAIGitCommand {
    <#
    .SYNOPSIS
        The /git command — drives the pure-PowerShell git engine against the active session repo.
    .DESCRIPTION
        Parses a subcommand (init/status/log/diff/add/commit/branch/checkout) and runs it against
        $script:genAISessionWorkingDir using the engine (no git.exe). Output goes through the dual-mode
        sink. Only human-typed subcommands run; no model output is executed.
    .PARAMETER CommandInput
        The argument string after /git (e.g. 'status', 'commit -m "msg"', 'log 5').
    .EXAMPLE
        /git status
    .NOTES
        PowerShell 7.6+. Registered as /git.
    #>
    [CmdletBinding()]
    param([string]$CommandInput)

    $arg = ([string]$CommandInput).Trim()
    $sub = if ($arg) { ($arg -split '\s+', 2)[0].ToLowerInvariant() } else { 'status' }
    $rest = if ($arg -and $arg -match '\s') { ($arg -split '\s+', 2)[1] } else { '' }
    $repo = [string]$script:genAISessionWorkingDir
    if ([string]::IsNullOrWhiteSpace($repo)) { $repo = (Get-Location).Path }

    if ($sub -ne 'init' -and -not (Test-GenAIGitRepo -RepoPath $repo).IsRepo) {
        Write-GenAIOutput -Text "`n* Not a git repository — run /git init`n" -Color 'Yellow'
        return
    }

    switch ($sub) {
        'init' {
            Initialize-GenAIGitRepo -RepoPath $repo
            Write-GenAIOutput -Text "`n* Initialized empty Git repository in $repo`n" -Color 'Green'
        }
        'status' {
            $st = Get-GenAIGitStatus -RepoPath $repo
            Write-GenAIOutput -Text '' -Color 'Gray'
            foreach ($ln in (Format-GenAIGitStatusLine -Status $st)) { Write-GenAIOutput -Text $ln.Text -Color $ln.Color }
            Write-GenAIOutput -Text '' -Color 'Gray'
        }
        default {
            Write-GenAIOutput -Text "`n* Unknown /git subcommand '$sub'`n" -Color 'Red'
        }
    }
}

Register-GenAISlashCommand -Name 'git' -Description 'Git for the session repo (/git status|log|diff|add|commit|branch|checkout|init)' -Type 'Action' -Action {
    param($CommandInput)
    Invoke-GenAIGitCommand -CommandInput $CommandInput
}
