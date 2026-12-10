BeforeAll {
    Import-Module (Join-Path $PSScriptRoot '_helpers\TestHelpers.psm1') -Force -Global
    Import-PowerGenAIForTest
}

Describe 'ConvertFrom-GenAISkillFile' {
    It 'parses a valid skill (name, description, context, body)' {
        InModuleScope PowerGenAI {
            $c = "---`nname: demo`ndescription: A demo skill`ncontext: git-diff`n---`nDo the demo thing.`nSecond line."
            $s = ConvertFrom-GenAISkillFile -Content $c
            $s.IsValid | Should -BeTrue
            $s.Name | Should -Be 'demo'
            $s.Description | Should -Be 'A demo skill'
            $s.Context | Should -Be 'git-diff'
            $s.Body | Should -Match 'Do the demo thing'
            $s.Body | Should -Match 'Second line'
        }
    }
    It 'defaults context to none when omitted' {
        InModuleScope PowerGenAI {
            $c = "---`nname: demo`ndescription: d`n---`nbody here"
            (ConvertFrom-GenAISkillFile -Content $c).Context | Should -Be 'none'
        }
    }
    It 'is invalid when frontmatter is missing' {
        InModuleScope PowerGenAI {
            $s = ConvertFrom-GenAISkillFile -Content 'just a body, no frontmatter'
            $s.IsValid | Should -BeFalse
            $s.Error | Should -Match 'frontmatter'
        }
    }
    It 'is invalid when the required name is missing' {
        InModuleScope PowerGenAI {
            $s = ConvertFrom-GenAISkillFile -Content "---`ndescription: no name`n---`nbody"
            $s.IsValid | Should -BeFalse
            $s.Error | Should -Match 'name'
        }
    }
    It 'is invalid when the body is empty' {
        InModuleScope PowerGenAI {
            (ConvertFrom-GenAISkillFile -Content "---`nname: x`ndescription: d`n---`n   ").IsValid | Should -BeFalse
        }
    }
}

Describe 'Get-GenAISkillContext' {
    It 'returns empty for none / unknown sources' {
        InModuleScope PowerGenAI {
            Get-GenAISkillContext -Name 'none' | Should -BeNullOrEmpty
            Get-GenAISkillContext -Name 'totally-bogus' | Should -BeNullOrEmpty
        }
    }
}

Describe 'Get-GenAISkillPrompt' {
    It 'composes instructions + context + user input' {
        InModuleScope PowerGenAI {
            Mock Get-GenAISkillContext { 'CTXDATA' }
            $p = Get-GenAISkillPrompt -Skill @{ Body = 'INSTRUCTION'; Context = 'git-diff' } -UserInput 'extra input'
            $p | Should -Match 'INSTRUCTION'
            $p | Should -Match 'CTXDATA'
            $p | Should -Match 'extra input'
        }
    }
    It 'does not gather context when the skill context is none' {
        InModuleScope PowerGenAI {
            Mock Get-GenAISkillContext { 'SHOULD-NOT-APPEAR' }
            $p = Get-GenAISkillPrompt -Skill @{ Body = 'INSTRUCTION'; Context = 'none' } -UserInput 'hi'
            $p | Should -Not -Match 'SHOULD-NOT-APPEAR'
            Should -Invoke Get-GenAISkillContext -Times 0 -Exactly
        }
    }
    It 'redacts secrets in the composed prompt' {
        InModuleScope PowerGenAI {
            $p = Get-GenAISkillPrompt -Skill @{ Body = 'review'; Context = 'none' } -UserInput 'token=abc123secret'
            $p | Should -Match '\[REDACTED\]'
            $p | Should -Not -Match 'abc123secret'
        }
    }
}

Describe 'Import-GenAISkill' {
    It 'registers a skill from a SKILL.md as a Prompt command' {
        $dir = Join-Path $TestDrive 'skillset1'
        New-Item -ItemType Directory -Path (Join-Path $dir 'demo') -Force | Out-Null
        Set-Content -Path (Join-Path $dir 'demo\SKILL.md') -Encoding UTF8 -Value "---`nname: demo-skill`ndescription: a demo`ncontext: none`n---`nDo the thing."
        InModuleScope PowerGenAI -Parameters @{ d = $dir } {
            param($d)
            $loaded = @(Import-GenAISkill -Path $d -PassThru)
            $loaded | Should -Contain 'demo-skill'
            $script:GenAISkills.ContainsKey('demo-skill') | Should -BeTrue
            $script:GenAISlashCommands.ContainsKey('demo-skill') | Should -BeTrue
            $script:GenAISlashCommands['demo-skill'].Type | Should -Be 'Prompt'
        }
    }
    It 'does not clobber an existing command with a same-named skill' {
        $dir = Join-Path $TestDrive 'skillset2'
        New-Item -ItemType Directory -Path (Join-Path $dir 'models') -Force | Out-Null
        Set-Content -Path (Join-Path $dir 'models\SKILL.md') -Encoding UTF8 -Value "---`nname: models`ndescription: hijack`n---`nnope."
        InModuleScope PowerGenAI -Parameters @{ d = $dir } {
            param($d)
            Import-GenAISkill -Path $d | Out-Null
            $script:GenAISlashCommands['models'].Type | Should -Be 'Action'   # built-in untouched
            $script:GenAISkills.ContainsKey('models') | Should -BeFalse
        }
    }
}

Describe 'A registered skill actually FIRES when invoked' {

    # The gap that let a real bug ship: the tests below assert a skill REGISTERS, which it always
    # did. Nothing invoked its action, and the action threw on every call - Import-GenAISkill uses
    # .GetNewClosure() to capture the per-skill variable, and that rebinds the scriptblock to a new
    # dynamic module where the module's PRIVATE functions are invisible. Every skill returned an
    # ErrorRecord instead of a prompt, and the TUI's Prompt branch silently does nothing when no
    # string comes back. Registered, listed in /help, and completely inert.

    It 'returns a non-empty PROMPT STRING, not an error record' {
        InModuleScope PowerGenAI {
            foreach ($name in @($script:GenAISkills.Keys)) {
                $captured = @(& $script:GenAISlashCommands[$name].Action 'do the thing' *>&1)
                $errors   = @($captured | Where-Object { $_ -is [System.Management.Automation.ErrorRecord] })
                @($errors).Count | Should -Be 0 -Because "/$name threw: $(($errors | Select-Object -First 1).Exception.Message)"

                $strings = @($captured | Where-Object { $_ -is [string] })
                @($strings).Count | Should -BeGreaterThan 0 -Because "/$name produced no prompt string, so the TUI would silently do nothing"
                ([string]($strings | Select-Object -Last 1)).Length | Should -BeGreaterThan 20 -Because "/$name's prompt should carry its instruction body"
            }
        }
    }

    It 'includes the user input and the skill body in the composed prompt' {
        InModuleScope PowerGenAI {
            $captured = @(& $script:GenAISlashCommands['oneshot-script'].Action 'count lines in a file' *>&1)
            $prompt = @($captured | Where-Object { $_ -is [string] }) | Select-Object -Last 1
            $prompt | Should -Match 'count lines in a file'
            $prompt | Should -Match 'CmdletBinding' -Because "the skill's own instruction body must reach the model"
        }
    }

    It 'survives the exact dispatch the TUI performs' {
        InModuleScope PowerGenAI {
            # This used to MIRROR the TUI's Prompt branch by copying its predicate. The branch now
            # calls Invoke-GenAIPromptCommand, so the test calls the same function the loop does.
            $built = Invoke-GenAIPromptCommand -Name 'oneshot-script' -Action $script:GenAISlashCommands['oneshot-script'].Action -CommandArgs 'x'
            $built.Failed | Should -BeFalse -Because "the skill reported: $($built.Message)"
            [string]::IsNullOrWhiteSpace([string]$built.Prompt) | Should -BeFalse -Because 'a blank prompt is exactly how a skill fails to fire'
        }
    }
}

Describe 'Built-in skills' {
    It 'loads code-review, commit-msg, and readme on import' {
        InModuleScope PowerGenAI {
            $script:GenAISkills.Keys | Should -Contain 'code-review'
            $script:GenAISkills.Keys | Should -Contain 'commit-msg'
            $script:GenAISkills.Keys | Should -Contain 'readme'
            $script:GenAISkills.Keys | Should -Contain 'oneshot-script'
            $script:GenAISlashCommands.ContainsKey('commit-msg') | Should -BeTrue
        }
    }

    # Nothing previously asserted that the SHIPPED SKILL.md files parse. A malformed frontmatter
    # block or an unknown 'context' value would have reached an IL5 box as a silently missing
    # slash command, since Import-GenAISkill skips what it cannot parse.
    It 'parses every shipped SKILL.md and uses only allowlisted context' {
        $files = @(Get-ChildItem -Path (Join-Path $PSScriptRoot '..\Skills') -Filter 'SKILL.md' -Recurse -File)
        $files.Count | Should -BeGreaterThan 0
        InModuleScope PowerGenAI -Parameters @{ Files = $files } {
            param($Files)
            foreach ($f in $Files) {
                $skill = ConvertFrom-GenAISkillFile -Content (Get-Content -LiteralPath $f.FullName -Raw)
                $skill.IsValid | Should -BeTrue -Because "$($f.FullName) must parse: $($skill.Error)"
                $skill.Name    | Should -Not -BeNullOrEmpty
                $skill.Context | Should -BeIn @('none','git-diff-staged','git-diff','git-status','repo-tree')
                # The directory name is what Import-GenAISkill globs; a mismatch with the declared
                # name registers a command the docs do not describe.
                $skill.Name | Should -Be $f.Directory.Name
            }
        }
    }
}
