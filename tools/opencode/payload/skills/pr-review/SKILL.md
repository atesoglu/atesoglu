---
name: Pull Request Review
description: Review a diff or pull request for genuine defects, regressions, security risks, and missing tests, with evidence.
---

# Pull Request Review

Use this skill for an independent review of a diff, branch, or pull request. The
goal is to find real problems, not to summarize or rewrite the change.

## Rules

- Do not edit files, create files, or run mutating commands.
- Read the surrounding code and callers needed to validate a finding.
- Report only findings you can support with evidence.
- Distinguish new problems from pre-existing issues.
- Prefer a small number of high-confidence findings over a checklist.

## Workflow

1. Establish the review scope: repository, target branch, merge base, head, and
   the full combined diff.
2. Read the request and acceptance criteria, then inspect commits when intent or
   intermediate behavior is unclear.
3. Trace affected call sites, interfaces, configuration, persisted data, and
   tests to understand impact.
4. Review selectively for correctness, regressions, error handling, security,
   data integrity, performance, concurrency, and compatibility.
5. Check edge cases, failure paths, validation, cleanup, and test coverage.
6. Verify that the implementation actually satisfies the stated requirements.

## Output contract

- Findings grouped as blocker, major, minor, or nit
- Each finding with `file:line`, the concrete problem, and the impact
- Missing or weak tests
- Open questions and assumptions
- Verdict: approve, approve with follow-ups, or request changes
