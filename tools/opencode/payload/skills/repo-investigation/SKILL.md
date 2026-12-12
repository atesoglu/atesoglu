---
name: Repository Investigation
description: Map an unfamiliar repository's architecture, entry points, conventions, tests, and risks before changing code.
---

# Repository Investigation

Use this skill when you need reliable context before a design or implementation
task. The goal is a working model of the repository, not a file inventory.

## Rules

- Do not modify code, tests, or configuration during investigation.
- Treat the source, build files, and tests as the source of truth over README claims.
- Follow references into the implementation; do not stop at declarations.
- Record evidence as `path:line` when it supports a conclusion.

## Workflow

1. **Shape:** inspect the top-level tree, README, build/package manifests,
   lockfiles, CI, containers, scripts, test layout, and migrations.
2. **Architecture:** identify the application type, languages, frameworks,
   modules, entry points, external services, persistence, auth, background work,
   and frontend/backend boundaries. Explain how the pieces interact.
3. **Execution paths:** trace the most important flows from entry point through
   validation, business logic, persistence or external calls, and error handling.
4. **Domain model:** identify core entities, ownership, invariants, and the
   components that depend on them.
5. **Conventions:** distinguish intentional patterns from accidental repetition
   across naming, module layout, errors, logging, config, APIs, state, data
   access, and tests.
6. **Tests:** determine what is tested, what is not, how to run the suites, and
   which important behaviors lack coverage.
7. **Risks:** note TODOs, dead code, duplication, tight coupling, hidden
   dependencies, fragile areas, and suspicious workarounds.

## Output contract

- Repository purpose and shape
- Architecture and major components
- Key execution paths and data flows
- Domain model and invariants
- Conventions worth preserving
- Test commands and coverage gaps
- Risks and open questions
- Recommended next step
