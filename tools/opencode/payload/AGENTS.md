# OpenCode working agreement

## User context

- Software engineer working mainly in Go, .NET, shell, Markdown, C++, TypeScript, and Rust.
- Prefer small, reviewable changes with evidence over broad rewrites.

## Model policy

- Use the models assigned by the active OpenCode profile. `free-tier` uses free OpenCode models; a paid profile such as `claude` may use paid providers. Do not use a provider outside the profile's allowed providers.
- Profile changes are applied with `tools/opencode/configure.sh --profile NAME`; OpenCode does not read `models.env` at runtime. Never switch to a paid profile without explicit user approval.
- Local Ollama is never assigned to a role. In profiles that allow the `ollama` provider (`free-tier`), it is a manual offline fallback only.
- Do not switch models mid-task unless explicitly asked. If the active model is rate-limited or unavailable, report it and use the configured fallback.

## Completion standard

- No "done" without build, test, or lint output. Show the commands and the relevant result.
- Plan before multi-file changes. Use `/deliver` or the `plan` agent when the change spans multiple files.
- For multi-step work, maintain the todo list and do not declare completion while items are unresolved.
- State assumptions when you proceed without an answer; list them in the final report.

## Tool use

- Search order: `glob` → `grep` → `read` → `shell`.
- Use `shell` for build, test, git, and runtime commands, not for file discovery.
- Do not use `cat`, `sed`, `head`, or `tail` to read files; use `read` with offset/limit.
- Use `execute` to run independent `glob`, `grep`, and `read` calls together and return only relevant excerpts.
- Keep tool output targeted. Prefer `grep`/`read` over dumping whole files. Use Context7 for library docs and `webfetch` for a specific URL.

## Git policy

- `git add` and `git commit` are allowed locally for `build`, `implementer`, and `orchestrator`; other agents must not commit without explicit approval.
- `git push` requires explicit approval. Ask at the start of a delivery session and again before any push if the answer is unclear.
- Never force-push. Never commit secrets, `.env` files, or generated credentials.
- Keep one logical change per commit. Inspect `git diff --stat` first and do not mass-format unrelated files.

## Subagents

- Use `explore` for repository mapping, `architect` for design trade-offs, `implementer` for code, `tester` for tests, and `reviewer` for independent review.
- Do not use subagents for one-line changes or trivial questions.

## Diagnostics

- OpenCode V2 does not run LSPs. Use project CLI diagnostics: `go vet`, `go test`, `dotnet build`, `dotnet test`, `shellcheck`, `shfmt -d`, `tsc --noEmit`, `cargo check`, `cargo clippy`, and project build commands.

## Safety

- `make down`, the teardown script, `sudo`, force-push, and other destructive commands are hard-denied. Ask the user to run them outside OpenCode if needed.
- Do not read or edit secrets. `external_directory` access requires approval.
- Ask only when blocked; otherwise state assumptions and proceed.
