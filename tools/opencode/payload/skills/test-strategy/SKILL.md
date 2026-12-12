---
name: Test Strategy
description: Design and implement the smallest reliable test suite for a behavior change, reproducing failures before fixing them.
---

# Test Strategy

Use this skill when a change needs a testing plan, new tests, or failure
reproduction. Match the repository's existing test framework and conventions.

## Rules

- Reproduce the current behavior before changing test code.
- Test behavior and contracts, not implementation details.
- Avoid brittle snapshots and broad integration tests unless the risk justifies them.
- Do not weaken assertions or delete tests just to make the suite pass.
- Do not change production code unless the task explicitly allows it.

## Workflow

1. Identify the behavior under test, the acceptance criteria, and the relevant
   production and test files.
2. Determine the existing test levels and commands: unit, integration, contract,
   end-to-end, and any coverage tooling.
3. List the important cases: happy path, boundaries, empty and invalid input,
   duplicates, ordering, failure handling, concurrency, and regressions.
4. Choose the smallest test level that proves each case. Add fixtures, builders,
   or fakes only when they remove real duplication.
5. Reproduce the failure first. If production code is wrong, report the defect
   and the failing test instead of silently fixing production code.
6. Run the focused test, then the relevant package or project suite. Report exact
   commands and results.

## Output contract

- Behavior and risk covered
- Cases added or intentionally skipped
- Test files changed
- Commands run and results
- Production defects found but not fixed
- Remaining coverage gaps
