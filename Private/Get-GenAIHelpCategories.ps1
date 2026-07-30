function Get-GenAIHelpCategories {
    <#
    .SYNOPSIS
        The ordered /help taxonomy: capability groups and their command names (data, not logic).
    .DESCRIPTION
        Single source of grouping + presentation order for /help and the /welcome overview. Each entry is
        @{ Title; Blurb; Commands }. A Docs.HelpCoverage test asserts every Public slash command is listed
        here; commands not listed fall into an "Other" group at render time. Pure.
    .EXAMPLE
        $cats = Get-GenAIHelpCategories
    .NOTES
        PowerShell 7.6+. Private (not exported).
    #>
    [CmdletBinding()]
    param()
    return @(
        @{ Title = 'CHAT & REPLIES';          Blurb = 'stream, retry, compact, export the conversation';        Commands = @('stream','retry','rewind','compact','tokens','copy','export','clear','usage','cost') }
        @{ Title = 'SESSIONS & CONTEXT';       Blurb = 'workspaces, persona role, standing context, memory, attachments'; Commands = @('session','role','context','remember','memory','recall','attach','init') }
        @{ Title = 'MODELS & PROVIDERS';       Blurb = 'switch model / AI backend';                              Commands = @('model','models','provider') }
        @{ Title = 'GIT, CHECKPOINTS & CODE';  Blurb = 'version control + AI code edits, human-gated';           Commands = @('git','checkpoint','apply') }
        @{ Title = 'TASKS (ORCHESTRATOR)';     Blurb = 'plan -> run -> verify a dev task';                       Commands = @('task') }
        @{ Title = 'HOST TRIAGE';              Blurb = 'read-only host analysis (secrets redacted)';             Commands = @('triage-processes','triage-services','triage-connections','triage-persistence','triage-tasks','triage-events','sysinfo','explain-error','summarize-log','vet-command') }
        @{ Title = 'UTILITIES';                Blurb = 'man pages, native run, files, screenshot, research';     Commands = @('man','run','ping','analyze-pdfs','getfilecontent','screenshot','review','research','doctor') }
        @{ Title = 'LOOK & FEEL';              Blurb = 'color theme, vim keybindings';                           Commands = @('theme','vimode') }
        @{ Title = 'EXTENDING & SKILLS';       Blurb = 'skills, build a new command, reload';                    Commands = @('skills','code-review','commit-msg','readme','oneshot-script','buildfeature','gauntlet','reload') }
        @{ Title = 'HELP & ONBOARDING';        Blurb = 'this overview';                                          Commands = @('welcome') }
    )
}
