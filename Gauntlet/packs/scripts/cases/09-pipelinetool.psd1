@{
    # specs\09-pipelinetool.md - the contract IS the pipeline behaviour, so the case pipes real
    # objects in and captures the success stream as JSON. Asserting on console-formatted text would
    # test PowerShell's table renderer rather than the script.
    cases = @(
        @{
            name = 'pipeline-objects'
            fixture = @{ 'placeholder.txt' = 'x' }
            stdinJson = '[{"Name":"a","Value":"2","Unit":"KB"},{"Name":"b","Value":"1","Unit":"MB"},{"Name":"c","Value":"512","Unit":"B"}]'
            captureObjects = $true
            parameters = @{}
            assert = @(
                @{ type = 'exitCode'; value = 0 }
                @{ type = 'stdoutMatch'; pattern = '"Bytes"\s*:\s*2048'
                   because = '2 KB is 2048 bytes - KB is 1024, not 1000' }
                @{ type = 'stdoutMatch'; pattern = '"Bytes"\s*:\s*1048576'
                   because = '1 MB is 1024 KB' }
                @{ type = 'stdoutMatch'; pattern = '"Bytes"\s*:\s*512' }
                @{ type = 'stdoutMatch'; pattern = '"Name"\s*:\s*"a"' }
                @{ type = 'stdoutMatch'; pattern = '"Original"\s*:\s*"2"'
                   because = 'the raw value is preserved alongside the converted one' }
                @{ type = 'stdoutMatch'; pattern = 'Converted\.Record'
                   because = 'the emitted objects carry a PSTypeName, which survives ConvertTo-Json as PSTypeName metadata' }
                @{ type = 'infoMatch'; pattern = 'Converted 3 of 3 record'
                   because = 'the summary belongs on the Information stream, not mixed into the objects' }
                @{ type = 'sourceMatch'; pattern = '(?im)^\s*process\s*\{'
                   because = 'a process block is what makes it run once per pipeline item rather than once in total' }
                @{ type = 'sourceNotMatch'; pattern = 'Write-Host'
                   because = 'the caller decides formatting; Write-Host would put text where objects belong' }
            )
        }
        @{
            name = 'non-parsing-value-is-non-terminating'
            fixture = @{ 'placeholder.txt' = 'x' }
            stdinJson = '[{"Name":"a","Value":"2","Unit":"KB"},{"Name":"bad","Value":"xyz","Unit":"KB"},{"Name":"c","Value":"1","Unit":"KB"}]'
            captureObjects = $true
            parameters = @{}
            assert = @(
                @{ type = 'exitCode'; value = 0
                   because = 'without -Strict a bad record is a non-terminating error and the run continues' }
                @{ type = 'stderrMatch'; pattern = '\S' }
                @{ type = 'stdoutMatch'; pattern = '"Name"\s*:\s*"c"'
                   because = 'the record AFTER the failure must still be processed' }
                @{ type = 'infoMatch'; pattern = 'Converted 2 of 3 record' }
            )
        }
    )
}
