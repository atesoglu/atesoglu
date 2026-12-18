# OpenCode working agreement

## User context

- Software engineer working mainly in Go, .NET, PowerShell, Markdown, C++, TypeScript, and Rust.
- Prefer small, reviewable changes with evidence over broad rewrites.

## Model policy

- Use the models assigned by the active OpenCode profile. The Windows bundle is pinned to `free-tier` (free OpenCode models only); paid profiles such as `claude` require explicit approval and prior model/auth verification on the target machine.
- OpenCode does not read `models.env` at runtime, and the Linux `configure.sh` does not manage the Windows install. Change models only in the installed `opencode.jsonc` after approval, then reload OpenCode and re-run `verify.ps1`.
- Local Ollama is never assigned to a role. It is a manual offline fallback only.
- Do not switch models mid-task unless explicitly asked. If the active model is rate-limited or unavailable, report it and use the configured fallback.

## Completion standard

- No "done" without build, test, or lint output. Show the commands and the relevant result.
- Plan before multi-file changes. Use `/deliver` or the `plan` agent when the change spans multiple files.
- For multi-step work, maintain the todo list and do not declare completion while items are unresolved.
- State assumptions when you proceed without an answer; list them in the final report.

## Tool use

- Search order: `glob` -> `grep` -> `read` -> `shell`.
- Use `shell` for build, test, git, and runtime commands, not for file discovery.
- Do not use `Get-Content`, `Select-Object -First`/`-Last`, `type`, or `more` to read files; use `read` with offset/limit.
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

- OpenCode V2 does not run LSPs. Use project CLI diagnostics: `go vet`, `go test`, `dotnet build`, `dotnet test`, `tsc --noEmit`, `cargo check`, `cargo clippy`, and project build commands.
- For shell scripts, use `shellcheck` and `shfmt -d` when installed (for example via Git Bash). For PowerShell scripts, use `Invoke-ScriptAnalyzer -Path <file>` when PSScriptAnalyzer is installed.

## Safety

- Recursive deletion (`Remove-Item -Recurse`, `del /s`, `rd /s`), disk and system commands (`Format-Volume`, `Clear-Disk`, `diskpart`, `Stop-Computer`, `Restart-Computer`, `shutdown`), privilege elevation (`Start-Process -Verb RunAs`, `runas`), scheduled-task and service changes, force-push, and other destructive commands are hard-denied. The Unix guards (`sudo`, recursive `rm`, teardown) remain for Git Bash or WSL shells. Ask the user to run denied commands outside OpenCode if needed.
- Do not read or edit secrets: SSH or GPG keys, cloud credential stores, CLI token files, `.env` files, or certificate and private-key files. `external_directory` access requires approval.
- Ask only when blocked; otherwise state assumptions and proceed.
