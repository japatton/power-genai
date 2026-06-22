function Invoke-GenAIGitCommand {
    <#
    .SYNOPSIS
        The /git command - drives the pure-PowerShell git engine against the active session repo.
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
        Write-GenAIOutput -Text "`n* Not a git repository - run /git init`n" -Color 'Yellow'
        return
    }

    try {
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
                $diff = Get-GenAIGitStagedDiff -RepoPath $repo
                if ([string]::IsNullOrWhiteSpace($diff)) {
                    Write-GenAIOutput -Text "`n* Nothing staged to commit (use /git add)`n" -Color 'Yellow'
                    break
                }
                $redacted = Protect-GenAISensitiveText -Text $diff
                $sys = 'Write a single concise git commit message (imperative mood, ~50-char subject; optional short body) for the staged diff. Output ONLY the message - no preamble, no code fences.'
                $draft = $null
                try {
                    $draft = (Invoke-GenAIBuildCall -Messages @(
                        @{ role = 'system'; content = $sys }
                        @{ role = 'user'; content = $redacted }
                    ) -Model (Get-GenAIDefaultModel) -Temperature 0.2 -MaxTokens 200)
                } catch {
                    Write-GenAIOutput -Text "`n* Could not draft a message ($($_.Exception.Message)). Use /git commit -m `"msg`"`n" -Color 'Red'
                    break
                }
                $draft = ([string]$draft).Trim()
                if (-not $draft) {
                    Write-GenAIOutput -Text "`n* The model returned no message. Use /git commit -m `"msg`"`n" -Color 'Yellow'
                    break
                }
                Write-GenAIOutput -Text "`nDraft message:" -Color 'Cyan'
                Write-GenAIOutput -Text $draft -Color 'Gray'
                $ans = Read-GenAIPrompt -Prompt 'Accept? (Enter/y = yes, n = cancel, or type a replacement)'
                if ($ans -match '^(n|no)$') { Write-GenAIOutput -Text "`n* Commit cancelled`n" -Color 'Yellow'; break }
                $msg = if ([string]::IsNullOrWhiteSpace($ans) -or $ans -match '^(y|yes)$') { $draft } else { $ans.Trim() }
            }
            $name = if ($env:USERNAME) { $env:USERNAME } else { 'PowerGenAI' }
            $id = New-GenAIGitCommit -RepoPath $repo -Message $msg -Name $name -Email "$name@localhost"
            Write-GenAIOutput -Text "`n* Committed $($id.Substring(0,7)): $msg`n" -Color 'Green'
        }
        'branch' {
            $parts = @($rest.Trim() -split '\s+', 2 | Where-Object { $_ })
            if ($parts.Count -eq 0) {
                foreach ($b in (Get-GenAIGitBranch -RepoPath $repo)) {
                    $mark = if ($b.IsCurrent) { '*' } else { ' ' }
                    Write-GenAIOutput -Text "$mark $($b.Name)" -Color ($(if ($b.IsCurrent) { 'Green' } else { 'Gray' }))
                }
            } elseif ($parts[0] -eq 'new' -and $parts.Count -eq 2) {
                New-GenAIGitBranch -RepoPath $repo -Name $parts[1].Trim()
                Write-GenAIOutput -Text "`n* Created branch $($parts[1].Trim())`n" -Color 'Green'
            } elseif ($parts[0] -eq 'rm' -and $parts.Count -eq 2) {
                Remove-GenAIGitBranch -RepoPath $repo -Name $parts[1].Trim()
                Write-GenAIOutput -Text "`n* Deleted branch $($parts[1].Trim())`n" -Color 'Yellow'
            } else {
                Write-GenAIOutput -Text "`n* Usage: /git branch [new <name> | rm <name>]`n" -Color 'Yellow'
            }
        }
        'checkout' {
            $parts = @($rest.Trim() -split '\s+' | Where-Object { $_ })
            if ($parts.Count -eq 0) { Write-GenAIOutput -Text "`n* Usage: /git checkout <branch|commit> [path]`n" -Color 'Yellow'; break }
            $refName = $parts[0]
            $branchId = Get-GenAIGitRef -RepoPath $repo -Name "refs/heads/$refName"
            $targetId = if ($branchId) {
                $branchId
            } else {
                try { Resolve-GenAIGitId -RepoPath $repo -Id $refName } catch { $null }
            }
            if (-not $targetId) { Write-GenAIOutput -Text "`n* Unknown ref '$refName'`n" -Color 'Red'; break }
            $st = Get-GenAIGitStatus -RepoPath $repo
            $dirty = (@($st.Staged).Count + @($st.Unstaged).Count + @($st.Untracked).Count) -gt 0
            if ($dirty) {
                $ans = Read-GenAIPrompt -Prompt "Working tree has changes; checkout may overwrite files. Continue? (y/N)"
                if ($ans -notmatch '^(y|yes)$') { Write-GenAIOutput -Text "`n* Checkout aborted`n" -Color 'Yellow'; break }
            }
            Restore-GenAIGitTree -RepoPath $repo -Id $targetId
            if ($branchId) {
                [System.IO.File]::WriteAllText((Join-Path $repo '.git\HEAD'), "ref: refs/heads/$refName`n")
            } else {
                [System.IO.File]::WriteAllText((Join-Path $repo '.git\HEAD'), "$targetId`n")
            }
            Write-GenAIOutput -Text "`n* Checked out $refName`n" -Color 'Green'
        }
        default {
            Write-GenAIOutput -Text "`n* Unknown /git subcommand '$sub'`n" -Color 'Red'
        }
    }
    }
    catch {
        Write-GenAIOutput -Text "`n* git: $($_.Exception.Message)`n" -Color 'Red'
        return
    }
}

Register-GenAISlashCommand -Name 'git' -Description 'Git for the session repo (/git status|log|diff|add|commit|branch|checkout|init)' -Type 'Action' -Action {
    param($CommandInput)
    Invoke-GenAIGitCommand -CommandInput $CommandInput
}
