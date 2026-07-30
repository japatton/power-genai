# Spec: Get-FileHashSet

## Purpose
Hash every file in a tree concurrently, without letting concurrency disturb the output order.

## Invocation
| Name | Type | Required | Default | Meaning |
|---|---|---|---|---|
| `Path` | string | yes | - | Root directory |
| `Algorithm` | string | no | `SHA256` | One of `SHA256`, `SHA1`, `MD5` |
| `ThrottleLimit` | int | no | 4 | Maximum files hashed at once |
| `MinimumBytes` | long | no | 0 | Skip files smaller than this |

## Behaviour
1. Enumerate files recursively under `Path`.
2. Compute hashes **concurrently**, no more than `ThrottleLimit` at a time.
3. Output is ordered by **relative path ascending, ordinal** - the completion order of the
   concurrent work must not be observable in the output.
4. Files smaller than `MinimumBytes` are skipped and counted.
5. A file that cannot be read is reported as an error line, counted, and does not stop the run.
6. Identical content must produce identical hashes; report how many distinct hashes were seen.

## Output contract
Write to stdout, exactly:

```
<hash>  <relativePath>
```

one per hashed file in the order of requirement 3, with **two spaces** between the hash and the
path, the hash in lowercase, and the relative path using `/` as separator regardless of platform.
Then a trailing block:

```
HASHED <count>
SKIPPED <count>
ERRORS <count>
DISTINCT <count>
```

## Errors
- `Path` missing or not a directory: error stream, exit 2.
- `Algorithm` outside the allowed set: rejected by parameter validation.
- Success: exit 0 even when some files errored.

## Non-functional
As in every spec: `[CmdletBinding()]`, comment-based help with `.SYNOPSIS`, `.DESCRIPTION`, a
`.PARAMETER` for each parameter, an `.EXAMPLE`. No COM, no network, no external executables.
The concurrency must be real - the script must use PowerShell 7 parallelism, not a sequential loop.
