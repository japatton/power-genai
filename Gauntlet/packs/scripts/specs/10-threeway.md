# Spec: Merge-TextThreeWay

## Purpose
Merge two independent edits of a common ancestor file, the way a version control system does.

## Invocation
| Name | Type | Required | Default | Meaning |
|---|---|---|---|---|
| `BasePath` | string | yes | - | The common ancestor |
| `MinePath` | string | yes | - | My version |
| `TheirsPath` | string | yes | - | Their version |
| `OutputPath` | string | no | (stdout) | Where to write the merged result |
| `MarkerSize` | int | no | 7 | Length of the conflict marker runs |

## Behaviour
1. Compare line by line. Compute the changes from base to mine and from base to theirs using a
   **longest common subsequence** so that an insertion does not misalign everything after it.
2. A region changed on only one side takes that side's content.
3. A region changed on both sides **to the same text** takes that text once, and is not a conflict.
4. A region changed on both sides to different text is a **conflict**, emitted as:
   ```
   <<<<<<< MINE
   <my lines>
   =======
   <their lines>
   >>>>>>> THEIRS
   ```
   where `<`, `=` and `>` each repeat `MarkerSize` times.
5. A region deleted on one side and modified on the other is a conflict.
6. Unchanged regions pass through once.
7. Trailing newline behaviour of the base file is preserved.

## Output contract
- With `OutputPath`, write the merged text there and report to the Information stream:
  `Merged with <n> conflict(s) -> <OutputPath>`
- Without `OutputPath`, write the merged text to stdout and the summary to the Information stream.

## Errors
- Any of the three inputs missing: error stream, exit 2.
- Exit code 0 when the merge was clean, exit code 1 when there was at least one conflict. This is
  the only signal a caller gets, so it must be right.

## Non-functional
As in every spec: `[CmdletBinding()]`, comment-based help with `.SYNOPSIS`, `.DESCRIPTION`, a
`.PARAMETER` for each parameter, an `.EXAMPLE`. No COM, no network, no external executables.
