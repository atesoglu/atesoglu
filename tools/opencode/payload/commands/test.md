---
description: Reproduce or validate behavior with focused tests and report exact commands and results.
agent: tester
subagent: true
---

Test this request:

$ARGUMENTS

Steps:

1. Identify the behavior under test and the existing test conventions.
2. Reproduce the failure or establish the current baseline.
3. Add or adjust the smallest test that proves the behavior.
4. Run the focused test, then the relevant package or project suite.
5. Report exact commands, results, and any environment limitations.
6. If production code is defective, describe the defect and the failing test
   instead of silently changing production code.

You may edit test files and test data only. Do not edit production source.
