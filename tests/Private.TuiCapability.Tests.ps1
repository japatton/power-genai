BeforeAll {
    Import-Module (Join-Path $PSScriptRoot '_helpers\TestHelpers.psm1') -Force -Global
    Import-PowerGenAIForTest
}

Describe 'Get-GenAITerminalCapability' {
    BeforeEach {
        InModuleScope PowerGenAI {
            $script:savedEnv = @{
                WT = $env:WT_SESSION; CT = $env:COLORTERM
                NS = $env:POWERGENAI_NOSIXEL; NA = $env:POWERGENAI_NOANIM; NC = $env:POWERGENAI_NOCOLOR
            }
            $env:WT_SESSION = $null; $env:COLORTERM = $null
            $env:POWERGENAI_NOSIXEL = $null; $env:POWERGENAI_NOANIM = $null; $env:POWERGENAI_NOCOLOR = $null
        }
    }
    AfterEach {
        InModuleScope PowerGenAI {
            $env:WT_SESSION = $script:savedEnv.WT; $env:COLORTERM = $script:savedEnv.CT
            $env:POWERGENAI_NOSIXEL = $script:savedEnv.NS; $env:POWERGENAI_NOANIM = $script:savedEnv.NA
            $env:POWERGENAI_NOCOLOR = $script:savedEnv.NC
        }
    }
    It 'grants everything under Windows Terminal with no opt-outs' {
        InModuleScope PowerGenAI {
            $env:WT_SESSION = 'abc123'
            $c = Get-GenAITerminalCapability
            $c.TrueColor | Should -BeTrue
            $c.Sixel | Should -BeTrue
            $c.Anim | Should -BeTrue
        }
    }
    It 'denies sixel and truecolor off Windows Terminal, but COLORTERM grants truecolor' {
        InModuleScope PowerGenAI {
            $c = Get-GenAITerminalCapability
            $c.TrueColor | Should -BeFalse
            $c.Sixel | Should -BeFalse
            $env:COLORTERM = 'truecolor'
            (Get-GenAITerminalCapability).TrueColor | Should -BeTrue
            (Get-GenAITerminalCapability).Sixel | Should -BeFalse
        }
    }
    It 'honors POWERGENAI_NOSIXEL and POWERGENAI_NOANIM independently' {
        InModuleScope PowerGenAI {
            $env:WT_SESSION = 'abc123'
            $env:POWERGENAI_NOSIXEL = '1'
            $c = Get-GenAITerminalCapability
            $c.Sixel | Should -BeFalse
            $c.Anim | Should -BeTrue
            $env:POWERGENAI_NOSIXEL = $null
            $env:POWERGENAI_NOANIM = '1'
            $c = Get-GenAITerminalCapability
            $c.Sixel | Should -BeTrue
            $c.Anim | Should -BeFalse
        }
    }
    It 'POWERGENAI_NOCOLOR kills animation' {
        InModuleScope PowerGenAI {
            $env:WT_SESSION = 'abc123'
            $env:POWERGENAI_NOCOLOR = '1'
            (Get-GenAITerminalCapability).Anim | Should -BeFalse
        }
    }
}
