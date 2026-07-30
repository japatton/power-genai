# Spec: Read-LayeredConfig

## Purpose
Read an INI-style configuration file that can pull in other files and refer to its own values.

## Invocation
| Name | Type | Required | Default | Meaning |
|---|---|---|---|---|
| `Path` | string | yes | - | Root configuration file |
| `Section` | string | no | (all) | Print only this section |

## Input format
- `[name]` starts a section. Keys before any section belong to section `global`.
- `key = value`. Whitespace around the key and the value is trimmed. The first `=` separates;
  later `=` characters belong to the value.
- `#` or `;` at the **start of a trimmed line** is a comment. A `#` inside a value is not.
- Blank lines are ignored.
- `@include <relativePath>` pulls in another file **at that point**, resolved relative to the
  directory of the file containing the directive.
- A value may contain `${section:key}` references, resolved after all files are read.
  `${key}` with no section refers to a key in the same section as the value being resolved.

## Behaviour
1. Later definitions of the same `section:key` **override** earlier ones. Included content counts
   as appearing at the point of the `@include`.
2. Record every duplicate definition: the `section:key`, the file, and the 1-based line number of
   each definition.
3. `@include` cycles must be detected and reported, not followed. A file already on the include
   stack is skipped.
4. Interpolation is recursive: a resolved value may itself contain a reference. An interpolation
   cycle must be detected and reported, and the value left with its unresolved `${...}` text intact.
5. A reference to a key that does not exist is reported, and left unresolved in the value.

## Output contract
Write to stdout, exactly:

```
[<section>]
<key> = <resolvedValue>
```

sections in ascending ordinal order, keys within a section in ascending ordinal order, one blank
line between sections. Then, if any exist, in this order:

```
DUPLICATES
<section>:<key> <file>:<line> <file>:<line>
INCLUDE CYCLES
<file> -> <file>
UNRESOLVED
<section>:<key> ${<reference>}
```

Every `<file>` in a diagnostic is the file's **name only** (`base.ini`), never a full path.
Within `DUPLICATES`, the `<file>:<line>` references are in the order the definitions were read.

Omit a diagnostic header entirely when it has no entries. When `-Section` is given, print only that
section's block, but report diagnostics for the whole configuration.

## Errors
- `Path` missing: error stream, exit 2.
- An `@include` naming a file that does not exist: reported to the error stream, the include
  skipped, and the run continues; exit code 5 at the end if any include was missing.
- Success: exit 0.

## Non-functional
As in every spec: `[CmdletBinding()]`, comment-based help with `.SYNOPSIS`, `.DESCRIPTION`, a
`.PARAMETER` for each parameter, an `.EXAMPLE`. No COM, no network, no external executables.
