# Spec: Convert-RecordSet

## Purpose
A pipeline-native tool: it accepts objects from the pipeline, transforms them, and emits typed
objects that downstream cmdlets can consume.

## Invocation
| Name | Type | Required | Pipeline | Meaning |
|---|---|---|---|---|
| `InputObject` | psobject | yes | ByValue | The record to convert |
| `Name` | string | yes | ByPropertyName | Record name |
| `Value` | string | yes | ByPropertyName | Raw value to convert |
| `Unit` | string | no | ByPropertyName | One of `B`, `KB`, `MB`, `GB`; default `B` |
| `Strict` | switch | no | - | Turn a conversion failure into a terminating error |

## Behaviour
1. The script is a **script file that behaves as an advanced function**: `[CmdletBinding()]`, a
   `param()` block declaring the pipeline bindings above, and `begin` / `process` / `end` blocks.
   The `process` block runs once per pipeline item.
2. `Value` is converted to a byte count using `Unit`, where `KB` is 1024 bytes, `MB` is 1024 KB and
   `GB` is 1024 MB. The conversion must not use `[int]`/`[long]` casting for validation.
3. Each successful record emits **one object** with:
   - a `PSTypeName` of `Converted.Record`
   - properties `Name` (string), `Bytes` (long), `Unit` (string), `Original` (string)
4. A record whose `Value` does not parse emits a **non-terminating** error via `Write-Error` and
   continues, unless `-Strict`, in which case it is a terminating error via `throw` or
   `$PSCmdlet.ThrowTerminatingError`.
5. `begin` emits nothing. `end` writes one line to the **Information stream**:
   `Converted <ok> of <total> record(s)`.
6. The script must work both when piped to (`$records | ./script.ps1`) and when called with
   explicit parameters for a single record.

## Output contract
Objects only on the success stream - **no `Write-Host`, no formatted text**. The caller decides
formatting. The summary goes to the Information stream, the failures to the error stream.

## Errors
- A non-parsing `Value` without `-Strict`: non-terminating error, run continues, exit 0.
- A non-parsing `Value` with `-Strict`: terminating, exit code 1.
- Success: exit 0.

## Non-functional
As in every spec: `[CmdletBinding()]`, comment-based help with `.SYNOPSIS`, `.DESCRIPTION`, a
`.PARAMETER` for each parameter, an `.EXAMPLE`. No COM, no network, no external executables.
