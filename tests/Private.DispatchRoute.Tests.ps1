BeforeAll {
    Import-Module (Join-Path $PSScriptRoot '_helpers\TestHelpers.psm1') -Force -Global
    Import-PowerGenAIForTest
}

Describe 'Get-GenAIDispatchRoute' {
    BeforeAll {
        $script:reg = @{
            'code-review'  = @{ Type = 'Prompt'; Action = { 'p' } }
            'usage'        = @{ Type = 'Action'; Action = { } }
            'task'         = @{ Type = 'Action'; Action = { } }
            'buildfeature' = @{ Type = 'Prompt'; Action = { } }
            'legacy'       = @{ Type = 'Action'; Action = { } }
        }
    }

    It 'routes <Line> to <Kind>' -ForEach @(
        @{ Line = '';                         Kind = 'Empty';   Name = '';            Rest = '' }
        @{ Line = '   ';                      Kind = 'Empty';   Name = '';            Rest = '' }
        @{ Line = 'hello there';              Kind = 'Chat';    Name = '';            Rest = 'hello there' }
        @{ Line = '# prefer short answers';   Kind = 'Note';    Name = '';            Rest = 'prefer short answers' }
        @{ Line = '#';                        Kind = 'Note';    Name = '';            Rest = '' }
        @{ Line = '!Get-Date -Format o';      Kind = 'Native';  Name = '';            Rest = 'Get-Date -Format o' }
        @{ Line = '/exit';                    Kind = 'Exit';    Name = 'exit';        Rest = '' }
        @{ Line = '/QUIT';                    Kind = 'Exit';    Name = 'quit';        Rest = '' }
        @{ Line = '/help';                    Kind = 'Help';    Name = 'help';        Rest = '' }
        @{ Line = '?';                        Kind = 'Help';    Name = 'help';        Rest = '' }
        @{ Line = '/code-review be strict';   Kind = 'Prompt';  Name = 'code-review'; Rest = 'be strict' }
        @{ Line = '/Code-Review';             Kind = 'Prompt';  Name = 'code-review'; Rest = '' }
        @{ Line = '/usage';                   Kind = 'Action';  Name = 'usage';       Rest = '' }
        @{ Line = '/nope arg';                Kind = 'Unknown'; Name = 'nope';        Rest = 'arg' }
    ) {
        InModuleScope PowerGenAI -Parameters @{ Line = $Line; Kind = $Kind; Name = $Name; Rest = $Rest; Reg = $script:reg } {
            param($Line, $Kind, $Name, $Rest, $Reg)
            $route = Get-GenAIDispatchRoute -UserInput $Line -Registry $Reg
            $route.Kind | Should -Be $Kind
            $route.Name | Should -Be $Name
            $route.Args | Should -Be $Rest
        }
    }

    It 'keeps everything after the first space as ONE argument string' {
        InModuleScope PowerGenAI -Parameters @{ Reg = $script:reg } {
            param($Reg)
            (Get-GenAIDispatchRoute -UserInput '/usage a  b   c' -Registry $Reg).Args | Should -Be 'a  b   c'
        }
    }

    It 'an interactive command is never captured, even when its Type is Prompt' {
        InModuleScope PowerGenAI -Parameters @{ Reg = $script:reg } {
            param($Reg)
            # /buildfeature is Type Prompt here on purpose: precedence must be interactive first, or
            # its live prompts would be swallowed into a capture buffer.
            $route = Get-GenAIDispatchRoute -UserInput '/buildfeature a thing' -Registry $Reg -InteractiveCommands @('buildfeature', 'task')
            $route.Kind | Should -Be 'Interactive'
            (Get-GenAIDispatchRoute -UserInput '/task run all' -Registry $Reg -InteractiveCommands @('buildfeature', 'task')).Kind | Should -Be 'Interactive'
        }
    }

    It 'routes a modal command to Modal, after interactive and before type' {
        InModuleScope PowerGenAI -Parameters @{ Reg = $script:reg } {
            param($Reg)
            (Get-GenAIDispatchRoute -UserInput '/legacy' -Registry $Reg -ModalCommands @('legacy')).Kind | Should -Be 'Modal'
            (Get-GenAIDispatchRoute -UserInput '/legacy' -Registry $Reg -InteractiveCommands @('legacy') -ModalCommands @('legacy')).Kind | Should -Be 'Interactive'
        }
    }

    It 'does not treat an interactive or modal NAME as registered when the registry lacks it' {
        InModuleScope PowerGenAI {
            (Get-GenAIDispatchRoute -UserInput '/task' -Registry @{} -InteractiveCommands @('task')).Kind | Should -Be 'Unknown'
        }
    }

    It 'a slash only at the START is a command; elsewhere the line is chat' {
        InModuleScope PowerGenAI -Parameters @{ Reg = $script:reg } {
            param($Reg)
            (Get-GenAIDispatchRoute -UserInput 'what does /usage do' -Registry $Reg).Kind | Should -Be 'Chat'
            (Get-GenAIDispatchRoute -UserInput 'why? because' -Registry $Reg).Kind | Should -Be 'Chat'
        }
    }

    It 'classifies every command in the REAL registry without throwing' {
        InModuleScope PowerGenAI {
            foreach ($name in @($script:GenAISlashCommands.Keys)) {
                $route = Get-GenAIDispatchRoute -UserInput ("/$name some args") -Registry $script:GenAISlashCommands -InteractiveCommands @('buildfeature', 'task')
                $route.Kind | Should -BeIn @('Interactive', 'Prompt', 'Action') -Because "/$name is registered"
                $route.Name | Should -Be ([string]$name).ToLower()
            }
        }
    }
}

Describe 'Invoke-GenAIPromptCommand' {
    It 'returns the LAST string as the prompt and everything else as notices' {
        InModuleScope PowerGenAI {
            $r = Invoke-GenAIPromptCommand -Name 'demo' -CommandArgs 'x' -Action {
                param($a)
                Write-Host 'collecting...'
                'first string'
                "final prompt for $a"
            }
            $r.Prompt | Should -Be 'final prompt for x'
            $r.Failed | Should -BeFalse
            $r.Message | Should -BeNullOrEmpty
            @($r.Notices).Count | Should -Be 1
            $r.Notices[0] | Should -BeOfType ([System.Management.Automation.InformationRecord])
        }
    }

    It 'reports an action that THROWS instead of returning silence' {
        InModuleScope PowerGenAI {
            $r = Invoke-GenAIPromptCommand -Name 'broken' -Action { throw 'context unavailable' }
            $r.Prompt | Should -BeNullOrEmpty
            $r.Failed | Should -BeTrue
            $r.Message | Should -Match '^Command failed: /broken'
            $r.Message | Should -Match 'context unavailable'
        }
    }

    It 'reports the exact failure that made every skill inert: a helper that is not visible' {
        InModuleScope PowerGenAI {
            $r = Invoke-GenAIPromptCommand -Name 'skill' -Action { param($a) Get-GenAINoSuchHelperForThisTest -X $a } -CommandArgs 'x'
            $r.Failed | Should -BeTrue
            $r.Message | Should -Match 'Get-GenAINoSuchHelperForThisTest'
        }
    }

    It 'reports an action that emits NOTHING AT ALL' {
        InModuleScope PowerGenAI {
            $r = Invoke-GenAIPromptCommand -Name 'quiet' -Action { }
            $r.Prompt | Should -BeNullOrEmpty
            $r.Failed | Should -BeFalse
            $r.Message | Should -Match '/quiet produced no prompt'
        }
    }

    It 'adds no message when the action explained itself with a notice' {
        InModuleScope PowerGenAI {
            # e.g. /explain-error with no error to explain: the notice IS the answer.
            $r = Invoke-GenAIPromptCommand -Name 'explain' -Action { Write-Host 'No error to explain.' }
            $r.Prompt | Should -BeNullOrEmpty
            $r.Message | Should -BeNullOrEmpty
            @($r.Notices).Count | Should -Be 1
        }
    }

    # The -ErrorAction is explicit in both: a bare Write-Error is non-terminating or terminating
    # depending on the caller's $ErrorActionPreference, and build.ps1 runs the suite under 'Stop'
    # while a direct Invoke-Pester runs it under 'Continue'. The reason must be visible either way.
    It 'flags a non-terminating error as a failure and keeps the record for display' {
        InModuleScope PowerGenAI {
            $r = Invoke-GenAIPromptCommand -Name 'warny' -Action { Write-Error 'could not read the log' -ErrorAction Continue }
            $r.Failed | Should -BeTrue
            @($r.Notices | Where-Object { $_ -is [System.Management.Automation.ErrorRecord] }).Count | Should -Be 1
        }
    }

    It 'flags the same error as a failure when it terminates, and carries its text in the message' {
        InModuleScope PowerGenAI {
            $r = Invoke-GenAIPromptCommand -Name 'warny' -Action { Write-Error 'could not read the log' -ErrorAction Stop }
            $r.Failed | Should -BeTrue
            $r.Message | Should -Match 'could not read the log'
        }
    }

    It 'treats a whitespace-only string as no prompt' {
        InModuleScope PowerGenAI {
            $r = Invoke-GenAIPromptCommand -Name 'blank' -Action { '   ' }
            $r.Prompt | Should -BeNullOrEmpty
            $r.Message | Should -Match 'produced no prompt'
        }
    }

    It 'builds a real prompt for every registered Prompt command that needs no host state' {
        InModuleScope PowerGenAI {
            foreach ($name in @($script:GenAISkills.Keys)) {
                $r = Invoke-GenAIPromptCommand -Name $name -Action $script:GenAISlashCommands[$name].Action -CommandArgs 'do the thing'
                $r.Failed | Should -BeFalse -Because "/$name reported: $($r.Message)"
                $r.Prompt.Length | Should -BeGreaterThan 20 -Because "/$name must reach the model"
            }
        }
    }
}

Describe 'Invoke-GenAITuiLoop dispatch wiring' {
    # The loop body needs a real console, so its wiring is pinned by source text (the same technique
    # Private.SessionSwitchNotice/TaskResumeNudge use). What these protect: the loop must act on the
    # tested classifier and the tested prompt helper, not on a private re-implementation of either.
    It 'classifies through Get-GenAIDispatchRoute and builds prompts through Invoke-GenAIPromptCommand' {
        InModuleScope PowerGenAI {
            $body = [string]${function:Invoke-GenAITuiLoop}
            $body | Should -Match 'Get-GenAIDispatchRoute -UserInput \$userInput'
            $body | Should -Match 'Invoke-GenAIPromptCommand -Name \$cmdName'
        }
    }

    It 'no longer swallows a throwing command into an empty capture' {
        InModuleScope PowerGenAI {
            $body = [string]${function:Invoke-GenAITuiLoop}
            $body | Should -Not -Match 'catch\s*\{\s*\$captured\s*=\s*@\(\)\s*\}'
        }
    }

    It 'displays the helper''s message so a failed Prompt command is visible' {
        InModuleScope PowerGenAI {
            $body = [string]${function:Invoke-GenAITuiLoop}
            $body | Should -Match 'if \(\$built\.Message\)[\s\S]{0,200}Add-GenAITuiLine'
        }
    }
}
