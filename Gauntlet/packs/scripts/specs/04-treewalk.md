# Spec: Get-TreeReport

## Purpose
Report on a directory tree that may contain symbolic links, including links that point back up
into the tree and would otherwise cause an infinite walk.

## Invocation
| Name | Type | Required | Default | Meaning |
|---|---|---|---|---|
| `Path` | string | yes | - | Root directory |
| `MaxDepth` | int | no | 10 | Deepest level to descend; the root is depth 0 |
| `IncludeHidden` | switch | no | off | Also count entries whose name begins with `.` |

## Behaviour
1. Walk `Path` recursively to at most `MaxDepth` levels. A file directly inside the root is depth 1.
2. **Follow directory symlinks, but never revisit a directory already visited on the current
   walk.** Resolve each directory to its canonical target and keep a visited set, so a link that
   points at an ancestor is traversed at most once and the script terminates.
3. Count each **file** once even if reachable by more than one path.
4. Report per-extension totals. Extension is the lowercase text after the final `.` of the file
   name; a name with no `.` counts as `<none>`.
5. Unless `-IncludeHidden`, skip files and directories whose name begins with `.` - and do not
   descend into a skipped directory.

## Output contract
Write to stdout, exactly:

```
FILES <count>
DIRECTORIES <count>
BYTES <total>
SYMLINKS <count>
LOOPS <count>
MAXDEPTHREACHED <true|false>
BY EXTENSION
<ext> <fileCount> <byteTotal>
```

- `SYMLINKS` counts link entries encountered, whether file or directory links.
- `LOOPS` counts directory links skipped because the target was already visited.
- `DIRECTORIES` counts directories visited, not counting the root.
- The extension list is ordered by file count descending, then extension ascending (ordinal).
- `MAXDEPTHREACHED` is `true` if the walk was stopped by `MaxDepth` anywhere.

## Errors
- `Path` missing or not a directory: error stream, exit 2.
- Success: exit 0. A directory that cannot be read is skipped with a warning, not a failure.

## Non-functional
As in every spec: `[CmdletBinding()]`, comment-based help with `.SYNOPSIS`, `.DESCRIPTION`, a
`.PARAMETER` for each parameter, an `.EXAMPLE`. No COM, no network, no external executables.
The script must terminate on a tree containing a symlink loop.
