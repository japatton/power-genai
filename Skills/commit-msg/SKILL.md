---
name: commit-msg
description: Write a Conventional Commits message from the staged git diff
context: git-diff-staged
---

You are an expert at writing clear Conventional Commits messages. The user's staged git
diff is provided in the local context below.

Write ONE commit message for these staged changes:

- Subject line: `type(scope): summary` in the imperative mood, lower-case, no trailing
  period, <= 72 characters. Use an appropriate type (feat, fix, docs, refactor, test,
  chore, perf, build, ci). Scope is optional; include it only when it adds clarity.
- Blank line, then a body (only if the change warrants it) explaining WHAT changed and
  WHY, wrapped at ~72 columns. Use bullet points for multiple distinct changes.
- If the diff shows a breaking change, add a `BREAKING CHANGE:` footer.

Infer intent from the diff itself; do not ask follow-up questions. Output ONLY the commit
message inside a single fenced code block, with no extra commentary before or after.

If the local context is empty (nothing is staged), say so in one line and remind the user
to `git add` their changes first.
