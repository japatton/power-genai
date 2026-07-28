function Initialize-GenAIMemoryRepo {
    <#
    .SYNOPSIS
        Ensures the memory store is a git repository, so memory changes have history.
    .DESCRIPTION
        Idempotent. Creates the memory root if absent, git-inits it via the pure-PowerShell engine
        (no git binary - this has to work on an IL5 box), and writes a .gitignore excluding the
        recall-stats sidecar.

        One repo at the memory ROOT covers global/ and workspaces/ in a single history: the user
        thinks of "my memory" as one thing, and a per-scope repo would fragment an undo that spans a
        scope move.

        NEVER throws, and returns $false instead. History is protective, not essential; a store that
        cannot be versioned must still be writable. Callers treat $false as "history off this run".
    .PARAMETER Root
        Override for the memory store base dir (tests pass a TestDrive path).
    .EXAMPLE
        if (Initialize-GenAIMemoryRepo) { ... }
    .NOTES
        PowerShell 7.6+. Private (not exported). Never throws.
    #>
    [Diagnostics.CodeAnalysis.SuppressMessageAttribute('PSUseShouldProcessForStateChangingFunctions', '', Justification = 'Idempotent scaffolding; failures are swallowed by design.')]
    [CmdletBinding()]
    [OutputType([bool])]
    param([string]$Root)

    try {
        $repo = Get-GenAIMemoryPath -Scope root -Root $Root
        if (-not (Test-Path -LiteralPath $repo)) { New-Item -ItemType Directory -Path $repo -Force | Out-Null }
        Initialize-GenAIGitRepo -RepoPath $repo

        $state = Test-GenAIGitRepo -RepoPath $repo
        if ($state -and -not $state.Supported) { return $false }

        $ignore = Join-Path $repo '.gitignore'
        if (-not (Test-Path -LiteralPath $ignore)) {
            # The sidecar changes on nearly every turn; versioning it would bury real content
            # changes and defeat /memory undo. Staging is explicit-path anyway - this is here so a
            # user running real `git add -A` in the store gets the same answer.
            Set-Content -LiteralPath $ignore -Value ".recall-stats.json`n" -Encoding UTF8 -NoNewline
        }
        return $true
    } catch {
        return $false
    }
}
