---
description: Review the current diff independently for correctness, risks, and missing tests.
agent: reviewer
subagent: true
---

Review the current working-tree diff. If the user supplied a focus, honor it:

$ARGUMENTS

Steps:

1. Inspect `git status`, `git diff`, and `git diff --staged`.
2. Read enough surrounding code to judge the change in context.
3. Report findings by severity with `file:line` references.
4. Call out missing or weak tests, compatibility risks, and hidden assumptions.
5. End with a verdict: approve, approve with follow-ups, or request changes.

Do not edit files. Do not run mutating commands. Do not restate the diff.
