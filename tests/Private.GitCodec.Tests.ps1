BeforeAll {
    Import-Module (Join-Path $PSScriptRoot '_helpers\TestHelpers.psm1') -Force -Global
    Import-PowerGenAIForTest
}

Describe 'Get-GenAIGitObjectId — golden SHA-1s' {
    It 'hashes a blob to the canonical git id' {
        InModuleScope PowerGenAI {
            $bytes = [System.Text.Encoding]::ASCII.GetBytes("hello`n")
            Get-GenAIGitObjectId -Type 'blob' -Content $bytes | Should -Be 'ce013625030ba8dba906f756967f9e9ca394464a'
        }
    }
    It 'hashes the empty blob and empty tree to their canonical ids' {
        InModuleScope PowerGenAI {
            Get-GenAIGitObjectId -Type 'blob' -Content ([byte[]]@()) | Should -Be 'e69de29bb2d1d6434b8b29ae775ad8c2e48c5391'
            Get-GenAIGitObjectId -Type 'tree' -Content ([byte[]]@()) | Should -Be '4b825dc642cb6eb9a060e54bf8d69288fbee4904'
        }
    }
}

Describe 'Format/ConvertFrom framing round-trip' {
    It 'frames then parses back to the same type and content' {
        InModuleScope PowerGenAI {
            $c = [System.Text.Encoding]::ASCII.GetBytes('abc')
            $framed = Format-GenAIGitFramedObject -Type 'blob' -Content $c
            [System.Text.Encoding]::ASCII.GetString($framed) | Should -Be "blob 3`0abc"
            $p = ConvertFrom-GenAIGitFramed -Raw $framed
            $p.Type | Should -Be 'blob'
            $p.Size | Should -Be 3
            [System.Text.Encoding]::ASCII.GetString($p.Content) | Should -Be 'abc'
        }
    }
}

Describe 'ConvertFrom-GenAIGitTree' {
    It 'parses a single-entry tree (mode, name, raw sha)' {
        InModuleScope PowerGenAI {
            $sha = 'ce013625030ba8dba906f756967f9e9ca394464a'
            $shaBytes = for ($i = 0; $i -lt 40; $i += 2) { [Convert]::ToByte($sha.Substring($i, 2), 16) }
            $prefix = [System.Text.Encoding]::ASCII.GetBytes("100644 hello`0")
            $content = $prefix + [byte[]]$shaBytes
            $entries = @(ConvertFrom-GenAIGitTree -Content $content)
            $entries.Count | Should -Be 1
            $entries[0].Mode | Should -Be '100644'
            $entries[0].Name | Should -Be 'hello'
            $entries[0].Id   | Should -Be $sha
        }
    }
    It 'returns zero entries for an empty tree object, without throwing' {
        # A genuinely empty tree (e.g. a commit recording that a store had every fact deleted) has
        # zero-length Content. -Content used to be Mandatory, and PowerShell's parameter binder
        # rejects an explicit zero-length array argument for a Mandatory array parameter - this is
        # the exact crash that permanently blocked /memory undo at a delete-everything boundary.
        InModuleScope PowerGenAI {
            { ConvertFrom-GenAIGitTree -Content ([byte[]]@()) } | Should -Not -Throw
            @(ConvertFrom-GenAIGitTree -Content ([byte[]]@())).Count | Should -Be 0
        }
    }
}

Describe 'ConvertFrom-GenAIGitCommit / Identity' {
    It 'parses header fields and message' {
        InModuleScope PowerGenAI {
            $text = @(
                'tree 4b825dc642cb6eb9a060e54bf8d69288fbee4904'
                'parent 1111111111111111111111111111111111111111'
                'author A U Thor <a@x.com> 1700000000 -0500'
                'committer A U Thor <a@x.com> 1700000000 -0500'
                ''
                'first commit'
            ) -join "`n"
            $c = ConvertFrom-GenAIGitCommit -Content ([System.Text.Encoding]::UTF8.GetBytes($text))
            $c.Tree | Should -Be '4b825dc642cb6eb9a060e54bf8d69288fbee4904'
            @($c.Parents).Count | Should -Be 1
            $c.Parents[0] | Should -Be '1111111111111111111111111111111111111111'
            $c.Message | Should -Be 'first commit'
            $id = ConvertFrom-GenAIGitIdentity -Line $c.Committer
            $id.Name | Should -Be 'A U Thor'
            $id.Email | Should -Be 'a@x.com'
            $id.Date.ToUnixTimeSeconds() | Should -Be 1700000000
            $id.Date.Offset | Should -Be ([TimeSpan]::FromHours(-5))
        }
    }
}
