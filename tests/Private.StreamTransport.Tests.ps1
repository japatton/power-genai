# The two streaming transports were at 0% coverage: Invoke-GenAIStreamCall builds its request with
# [System.Net.HttpWebRequest]::Create and Invoke-GenAIClaudeStreamProcess with [Diagnostics.Process],
# neither of which Pester can mock. Everything ABOVE them was tested against mocks of them, so the
# request shape, the SSE read loop, EOF handling and the Esc-interrupt abort had never executed in a
# test.
#
# These tests run the real transports against HERMETIC LOCAL PEERS - a TcpListener bound to
# 127.0.0.1 on an OS-assigned port, and a fake `claude` on PATH. Nothing leaves the machine. It is
# a bounded, deliberate exception to "never hit the network or the real host", the same kind
# Private.VerifyCommand.Tests.ps1 makes for its child pwsh (see CLAUDE.md, Test conventions).

BeforeAll {
    Import-Module (Join-Path $PSScriptRoot '_helpers\TestHelpers.psm1') -Force -Global
    Import-PowerGenAIForTest

    # One-shot HTTP peer. A raw TcpListener rather than HttpListener: no http.sys URL reservation,
    # so it needs no elevation on Windows. Serves exactly one request with a canned response, then
    # (optionally) holds the socket open to simulate a stalled stream.
    function Start-TestSsePeer {
        param(
            [string[]]$Lines = @(),
            [int]$StatusCode = 200,
            [string]$Reason = 'OK',
            [int]$HoldOpenMs = 0
        )
        $listener = [System.Net.Sockets.TcpListener]::new([System.Net.IPAddress]::Loopback, 0)
        $listener.Start()
        $port = ([System.Net.IPEndPoint]$listener.LocalEndpoint).Port
        $shared = [hashtable]::Synchronized(@{ Request = ''; Error = ''; Stop = $false })
        $body = if ($Lines.Count -gt 0) { ($Lines -join "`n") + "`n" } else { '' }
        $head = "HTTP/1.1 $StatusCode $Reason`r`nContent-Type: text/event-stream`r`nConnection: close`r`n`r`n"
        $payload = [System.Text.Encoding]::UTF8.GetBytes($head + $body)
        $job = Start-ThreadJob -ArgumentList $listener, $shared, $payload, $HoldOpenMs -ScriptBlock {
            param($listener, $shared, $payload, $holdOpenMs)
            try {
                $client = $listener.AcceptTcpClient()
                try {
                    $stream = $client.GetStream()
                    $buf = [byte[]]::new(65536)
                    $ms = [System.IO.MemoryStream]::new()
                    while ($true) {
                        $n = $stream.Read($buf, 0, $buf.Length)
                        if ($n -le 0) { break }
                        $ms.Write($buf, 0, $n)
                        $text = [System.Text.Encoding]::UTF8.GetString($ms.ToArray())
                        $split = $text.IndexOf("`r`n`r`n")
                        if ($split -lt 0) { continue }
                        $need = 0
                        if ($text -match '(?im)^Content-Length:\s*(\d+)') { $need = [int]$Matches[1] }
                        $have = $ms.Length - [System.Text.Encoding]::UTF8.GetByteCount($text.Substring(0, $split + 4))
                        if ($have -ge $need) { break }
                    }
                    $shared.Request = [System.Text.Encoding]::UTF8.GetString($ms.ToArray())
                    $stream.Write($payload, 0, $payload.Length)
                    $stream.Flush()
                    # Interruptible hold, so teardown never waits out the simulated stall.
                    $until = [DateTime]::UtcNow.AddMilliseconds($holdOpenMs)
                    while (-not $shared.Stop -and [DateTime]::UtcNow -lt $until) { Start-Sleep -Milliseconds 50 }
                } finally { $client.Close() }
            } catch { $shared.Error = [string]$_ } finally { $listener.Stop() }
        }
        return @{ Port = $port; Shared = $shared; Job = $job; Listener = $listener }
    }

    function Stop-TestSsePeer {
        param($Peer)
        if (-not $Peer) { return }
        $Peer.Shared.Stop = $true
        try { $Peer.Listener.Stop() } catch { Write-Verbose 'peer already stopped' }
        $null = Wait-Job -Job $Peer.Job -Timeout 10
        Remove-Job -Job $Peer.Job -Force -ErrorAction SilentlyContinue
    }

    function New-TestDelta { param([string]$Text) 'data: ' + (@{ choices = @(@{ delta = @{ content = $Text } }) } | ConvertTo-Json -Depth 6 -Compress) }
}

Describe 'Invoke-GenAIStreamCall against a loopback SSE peer' {
    AfterEach { Stop-TestSsePeer -Peer $script:peer; $script:peer = $null }

    It 'sends a streaming POST with the auth header and returns the concatenated deltas' {
        $script:peer = Start-TestSsePeer -Lines @((New-TestDelta 'Hel'), '', (New-TestDelta 'lo'), '', 'data: [DONE]', '')
        InModuleScope PowerGenAI -Parameters @{ Port = $script:peer.Port } {
            param($Port)
            Mock Get-GenAIProviderRequest { @{ Uri = "http://127.0.0.1:$Port/v1/chat/completions"; AuthHeader = 'Bearer test-key' } }
            $script:stChunks = [System.Collections.Generic.List[string]]::new()
            $body = @{ model = 'm'; messages = @(@{ role = 'user'; content = 'hi' }) }
            $out = Invoke-GenAIStreamCall -Body $body -OnChunk { param($t) $script:stChunks.Add($t) }
            $out | Should -Be 'Hello'
            ($script:stChunks -join '|') | Should -Be 'Hel|lo'
            $script:genAIStreamInterrupted | Should -BeFalse
            $body.ContainsKey('stream') | Should -BeFalse -Because "the caller's hashtable must not be mutated"
        }
        $req = [string]$script:peer.Shared.Request
        $req | Should -Match '^POST /v1/chat/completions HTTP/1\.1'
        $req | Should -Match '(?im)^Authorization:\s*Bearer test-key'
        $req | Should -Match '(?im)^Accept:\s*text/event-stream'
        $sent = ($req -split "`r`n`r`n", 2)[1] | ConvertFrom-Json
        $sent.stream | Should -BeTrue
        $sent.model | Should -Be 'm'
        $sent.messages[0].content | Should -Be 'hi'
        $sent.PSObject.Properties.Name | Should -Not -Contain 'stream_options' -Because 'usage is opt-in so an unknown field cannot break the stream'
    }

    It 'asks for usage only with -IncludeUsage, and records the usage chunk' {
        $usage = 'data: ' + (@{ choices = @(); usage = @{ total_tokens = 42 } } | ConvertTo-Json -Depth 6 -Compress)
        $script:peer = Start-TestSsePeer -Lines @((New-TestDelta 'ok'), $usage, 'data: [DONE]')
        InModuleScope PowerGenAI -Parameters @{ Port = $script:peer.Port } {
            param($Port)
            Mock Get-GenAIProviderRequest { @{ Uri = "http://127.0.0.1:$Port/x"; AuthHeader = 'Bearer k' } }
            $script:genAILastUsage = $null
            Invoke-GenAIStreamCall -Body @{ model = 'm'; messages = @() } -IncludeUsage | Should -Be 'ok'
            [int]$script:genAILastUsage.total_tokens | Should -Be 42
        }
        $sent = (([string]$script:peer.Shared.Request) -split "`r`n`r`n", 2)[1] | ConvertFrom-Json
        $sent.stream_options.include_usage | Should -BeTrue
    }

    It 'returns what arrived when the peer closes without [DONE]' {
        $script:peer = Start-TestSsePeer -Lines @((New-TestDelta 'partial '), (New-TestDelta 'answer'))
        InModuleScope PowerGenAI -Parameters @{ Port = $script:peer.Port } {
            param($Port)
            Mock Get-GenAIProviderRequest { @{ Uri = "http://127.0.0.1:$Port/x"; AuthHeader = 'Bearer k' } }
            Invoke-GenAIStreamCall -Body @{ model = 'm'; messages = @() } | Should -Be 'partial answer'
        }
    }

    It 'skips comments, keep-alives and an unparseable chunk without failing the stream' {
        $script:peer = Start-TestSsePeer -Lines @(': keep-alive', (New-TestDelta 'a'), 'data: {not json', 'event: ping', (New-TestDelta 'b'), 'data: [DONE]')
        InModuleScope PowerGenAI -Parameters @{ Port = $script:peer.Port } {
            param($Port)
            Mock Get-GenAIProviderRequest { @{ Uri = "http://127.0.0.1:$Port/x"; AuthHeader = 'Bearer k' } }
            Invoke-GenAIStreamCall -Body @{ model = 'm'; messages = @() } | Should -Be 'ab'
        }
    }

    It 'THROWS on an HTTP <Code> so the caller can fall back to the buffered request' -ForEach @(@{ Code = 429; Reason = 'Too Many Requests' }, @{ Code = 502; Reason = 'Bad Gateway' }) {
        $script:peer = Start-TestSsePeer -StatusCode $Code -Reason $Reason
        InModuleScope PowerGenAI -Parameters @{ Port = $script:peer.Port } {
            param($Port)
            Mock Get-GenAIProviderRequest { @{ Uri = "http://127.0.0.1:$Port/x"; AuthHeader = 'Bearer k' } }
            { Invoke-GenAIStreamCall -Body @{ model = 'm'; messages = @() } } | Should -Throw
            $script:genAIStreamInterrupted | Should -BeFalse -Because 'a transport failure is not a user interrupt'
        }
    }

    It 'Esc mid-stall aborts promptly, keeps the partial, and signals the interrupt as data' {
        # One chunk, then the peer goes silent for 20s. Without the cooperative abort this blocks
        # until the peer closes; with it the call returns within a poll slice of ShouldStop firing.
        $script:peer = Start-TestSsePeer -Lines @((New-TestDelta 'so far')) -HoldOpenMs 20000
        InModuleScope PowerGenAI -Parameters @{ Port = $script:peer.Port } {
            param($Port)
            Mock Get-GenAIProviderRequest { @{ Uri = "http://127.0.0.1:$Port/x"; AuthHeader = 'Bearer k' } }
            $script:stSeen = $false
            $sw = [System.Diagnostics.Stopwatch]::StartNew()
            $out = Invoke-GenAIStreamCall -Body @{ model = 'm'; messages = @() } -OnChunk { param($t) $script:stSeen = $true } -ShouldStop { $script:stSeen }
            $sw.Stop()
            $out | Should -Be 'so far'
            $script:genAIStreamInterrupted | Should -BeTrue
            $sw.Elapsed.TotalSeconds | Should -BeLessThan 10 -Because 'the abort must not wait out the 20s stall'
        }
    }

    It 'resets a stale interrupt flag at the start of every call' {
        $script:peer = Start-TestSsePeer -Lines @((New-TestDelta 'x'), 'data: [DONE]')
        InModuleScope PowerGenAI -Parameters @{ Port = $script:peer.Port } {
            param($Port)
            Mock Get-GenAIProviderRequest { @{ Uri = "http://127.0.0.1:$Port/x"; AuthHeader = 'Bearer k' } }
            $script:genAIStreamInterrupted = $true
            $null = Invoke-GenAIStreamCall -Body @{ model = 'm'; messages = @() }
            $script:genAIStreamInterrupted | Should -BeFalse
        }
    }
}

Describe 'Invoke-GenAIClaudeStreamProcess against a fake claude on PATH' -Skip:$IsWindows {
    # Windows resolves a bare 'claude' through CreateProcess, which only finds a real .exe - a script
    # shim on PATH is not found there - so this block runs on Linux/macOS only. The read loop it
    # exercises is platform-neutral.
    BeforeAll {
        $script:fakeDir = Join-Path $TestDrive 'fakebin'
        $null = New-Item -ItemType Directory -Path $script:fakeDir -Force
        $script:fake = Join-Path $script:fakeDir 'claude'
        $script:origPath = $env:PATH
        $env:PATH = $script:fakeDir + [System.IO.Path]::PathSeparator + $env:PATH
        function Set-FakeClaude {
            param([string]$Script)
            Set-Content -LiteralPath $script:fake -Value ("#!/bin/sh`n" + $Script + "`n") -NoNewline -Encoding utf8NoBOM
            & chmod +x $script:fake
        }
    }
    AfterAll { $env:PATH = $script:origPath }

    It 'streams text deltas, then reports the session id and usage from the result line' {
        $delta1 = '{"type":"stream_event","event":{"type":"content_block_delta","delta":{"type":"text_delta","text":"Hel"}}}'
        $delta2 = '{"type":"stream_event","event":{"type":"content_block_delta","delta":{"type":"text_delta","text":"lo"}}}'
        $result = '{"type":"result","subtype":"success","is_error":false,"result":"Hello","session_id":"sess-1","usage":{"input_tokens":3,"output_tokens":2}}'
        Set-FakeClaude -Script ("cat > /dev/null`nprintf '%s\n' '$delta1' '$delta2' '$result'")
        InModuleScope PowerGenAI {
            $script:csChunks = [System.Collections.Generic.List[string]]::new()
            $r = Invoke-GenAIClaudeStreamProcess -ArgumentList @('-p') -StdinText 'hi' -OnChunk { param($t) $script:csChunks.Add($t) }
            $r.Interrupted | Should -BeFalse
            $r.ExitCode | Should -Be 0
            $r.IsError | Should -BeFalse
            $r.FullText | Should -Be 'Hello'
            ($script:csChunks -join '|') | Should -Be 'Hel|lo'
            $r.SessionId | Should -Be 'sess-1'
        }
    }

    It 'passes the prompt on stdin, never on the command line' {
        $marker = Join-Path $TestDrive 'stdin-seen.txt'
        Set-FakeClaude -Script ("cat > '$marker'`nprintf '%s\n' `"`$*`" > '$marker.args'")
        InModuleScope PowerGenAI -Parameters @{ Marker = $marker } {
            param($Marker)
            $null = Invoke-GenAIClaudeStreamProcess -ArgumentList @('-p', '--output-format', 'stream-json') -StdinText 'the secret prompt'
            (Get-Content -LiteralPath $Marker -Raw) | Should -Be 'the secret prompt'
            (Get-Content -LiteralPath "$Marker.args" -Raw) | Should -Not -Match 'secret prompt'
            (Get-Content -LiteralPath "$Marker.args" -Raw) | Should -Match '--output-format stream-json'
        }
    }

    It 'surfaces a non-zero exit without throwing' {
        Set-FakeClaude -Script "cat > /dev/null`necho 'boom' 1>&2`nexit 3"
        InModuleScope PowerGenAI {
            $r = Invoke-GenAIClaudeStreamProcess -ArgumentList @('-p') -StdinText 'hi'
            $r.ExitCode | Should -Be 3
            $r.Interrupted | Should -BeFalse
            $r.FullText | Should -BeNullOrEmpty
        }
    }

    It 'Esc kills a stalled child promptly and returns the partial with Interrupted set' {
        $delta = '{"type":"stream_event","event":{"type":"content_block_delta","delta":{"type":"text_delta","text":"so far"}}}'
        Set-FakeClaude -Script ("cat > /dev/null`nprintf '%s\n' '$delta'`nsleep 20")
        InModuleScope PowerGenAI {
            $script:csSeen = $false
            $sw = [System.Diagnostics.Stopwatch]::StartNew()
            $r = Invoke-GenAIClaudeStreamProcess -ArgumentList @('-p') -StdinText 'hi' -OnChunk { param($t) $script:csSeen = $true } -ShouldStop { $script:csSeen }
            $sw.Stop()
            $r.Interrupted | Should -BeTrue
            $r.IsError | Should -BeFalse -Because 'the kill was ours; its exit code is not an error'
            $r.FullText | Should -Be 'so far'
            $sw.Elapsed.TotalSeconds | Should -BeLessThan 10 -Because 'the kill must not wait out the 20s stall'
        }
    }
}
