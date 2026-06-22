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
        'log' {
            $max = 15
            if ($rest.Trim() -match '^\d+$') { $max = [int]$rest.Trim() }
            $commits = @(Get-GenAIGitLog -RepoPath $repo -Max $max)
            Write-GenAIOutput -Text '' -Color 'Gray'
            foreach ($ln in (Format-GenAIGitLogLine -Commits $commits)) { Write-GenAIOutput -Text $ln.Text -Color $ln.Color }
            Write-GenAIOutput -Text '' -Color 'Gray'
        }
        'diff' {
            $target = $rest.Trim().Trim('"')
            $paths = if ($target) { @($target) } else {
                $st = Get-GenAIGitStatus -RepoPath $repo
                @($st.Unstaged | ForEach-Object Path)
            }
            if ($paths.Count -eq 0) { Write-GenAIOutput -Text "`n* No changes to diff`n" -Color 'DarkGray'; break }
            foreach ($p in $paths) {
                $d = Get-GenAIGitDiff -RepoPath $repo -Path $p
                if ([string]::IsNullOrEmpty($d)) { continue }
                Write-GenAIOutput -Text "--- $p" -Color 'Cyan'
                foreach ($ln in (Format-GenAIGitDiffLine -DiffText $d)) { Write-GenAIOutput -Text $ln.Text -Color $ln.Color }
            }
        }
        'add' {
            $spec = $rest.Trim()
            if (-not $spec) { Write-GenAIOutput -Text "`n* Usage: /git add <path...> | .`n" -Color 'Yellow'; break }
            $paths = if ($spec -eq '.') { @(Get-GenAIGitWorkingFile -RepoPath $repo) } else { @($spec -split '\s+') }
            if ($paths.Count -eq 0) { Write-GenAIOutput -Text "`n* Nothing to add`n" -Color 'DarkGray'; break }
            Add-GenAIGitFile -RepoPath $repo -Path $paths
            Write-GenAIOutput -Text "`n* Staged $($paths.Count) file(s)`n" -Color 'Green'
        }
        'commit' {
            $msg = $null
            if ($rest -match '(?s)-m\s+(.+)$') { $msg = $Matches[1].Trim().Trim('"') }
            if (-not $msg) {
                Write-GenAIOutput -Text "`n* Provide a message: /git commit -m `"your message`"`n" -Color 'Yellow'
                break
            }
            $name = if ($env:USERNAME) { $env:USERNAME } else { 'PowerGenAI' }
            $id = New-GenAIGitCommit -RepoPath $repo -Message $msg -Name $name -Email "$name@localhost"
            Write-GenAIOutput -Text "`n* Committed $($id.Substring(0,7)): $msg`n" -Color 'Green'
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
