---
description: Run a substantial multi-step delivery workflow with planning, delegation, and verification.
agent: orchestrator
subagent: false
---

Deliver this request:

$ARGUMENTS

Workflow:

1. Restate the goal and constraints, then create a todo list.
2. Use `explore` to map the relevant code, tests, and conventions.
3. Use `architect` only if the change is non-trivial or has genuine design trade-offs.
4. Use `implementer` for the code change, with a bounded task and acceptance criteria.
5. Use `tester` for tests and verification.
6. Use `reviewer` for an independent diff review.
7. Verify the integrated result yourself.
8. Report files changed, commands run, evidence, remaining risks, and assumptions.

`git add` and `git commit` are allowed locally. `git commit --amend` and
`git push` require approval. Never force-push.
