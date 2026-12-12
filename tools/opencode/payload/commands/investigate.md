---
description: Map a repository or answer a codebase question without changing files.
agent: explore
subagent: true
---

Investigate this repository question:

$ARGUMENTS

Steps:

1. Start from the repository shape, build files, entry points, and tests.
2. Trace the relevant execution paths and data flow.
3. Find the files and symbols that answer the question.
4. Prefer targeted `grep` and `read` calls over dumping whole files.
5. Report absolute file paths, a concise explanation, and open questions.

Do not edit files. Shell commands must be read-only. Do not create temporary
files or reports.
