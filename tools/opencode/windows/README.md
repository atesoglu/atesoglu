# OpenCode harness for native Windows

This folder is a copy-and-adapt bundle for running the managed OpenCode V2
harness on a native Windows machine where OpenCode is already installed. It is
not installed by `tools/opencode/configure.sh` (which targets Unix shells) and
it does not run the V1 installer.

## Bundle layout

| Path                                | Purpose                                                                                                                     |
| ----------------------------------- | --------------------------------------------------------------------------------------------------------------------------- |
| `opencode.jsonc`                    | Windows configuration pinned to the `free-tier` models and provider allowlist, with Windows shell and secret-path policies. |
| `AGENTS.md`                         | Windows working agreement (PowerShell/Windows tooling, model and safety rules).                                             |
| `verify.ps1`                        | Read-only verification script for Windows PowerShell 5.1 and PowerShell 7.                                                  |
| `../payload/agents/*.md`            | Shared agent definitions copied into the installed config.                                                                  |
| `../payload/commands/*.md`          | Shared command definitions copied into the installed config.                                                                |
| `../payload/skills/<name>/SKILL.md` | Shared skill definitions copied into the installed config.                                                                  |

The static agent, command, and skill files stay in `../payload/` as the single
source of truth; do not duplicate or edit them only on the Windows side unless
the shared harness should change too.

Never copy `cli.json`, `service.json`, session/database/log files, auth or MCP
OAuth state, `.env` files, private keys, or credential stores. Those are runtime
or machine-local state.

## Apply

Run these commands on the target Windows machine from a checkout of this
repository. OpenCode V2 must already be installed and on `PATH`. Confirm that
first with:

```powershell
opencode --version
```

The version must report V2 (major version `2`). Do not run the V1 installer.

1. Find the config and home directories OpenCode actually uses:

   ```powershell
   opencode debug paths
   ```

   Use the `config` value as `$config` below. Stock Windows layout is XDG-style
   (`<home>\.config\opencode`) unless `XDG_CONFIG_HOME` or `OPENCODE_CONFIG_DIR`
   overrides it. The `home` line is where `~/` paths (worktrees and secret
   policies) expand.

2. Set `$config` to the `config` path from the previous output and copy the
   bundle:

   ```powershell
   $config = "C:\Users\you\.config\opencode"   # use the path printed by debug paths
   $repo = "C:\path\to\atesoglu"
   $stamp = Get-Date -Format "yyyyMMdd-HHmmss"

   # opencode.json conflicts with opencode.jsonc. Back it up and move it away.
   if (Test-Path -LiteralPath "$config\opencode.json") {
       Move-Item -LiteralPath "$config\opencode.json" -Destination "$config\opencode.json.$stamp.unmanaged.bak"
   }
   if (Test-Path -LiteralPath "$config\opencode.jsonc") {
       Copy-Item -LiteralPath "$config\opencode.jsonc" -Destination "$config\opencode.jsonc.$stamp.bak"
   }

   New-Item -ItemType Directory -Force -Path $config | Out-Null
   New-Item -ItemType Directory -Force -Path "$config\agents","$config\commands","$config\skills" | Out-Null

   Copy-Item "$repo\tools\opencode\windows\opencode.jsonc" "$config\opencode.jsonc" -Force
   Copy-Item "$repo\tools\opencode\windows\AGENTS.md" "$config\AGENTS.md" -Force
   Copy-Item "$repo\tools\opencode\payload\agents\*.md" "$config\agents\" -Force
   Copy-Item "$repo\tools\opencode\payload\commands\*.md" "$config\commands\" -Force
   Copy-Item "$repo\tools\opencode\payload\skills\*" "$config\skills\" -Recurse -Force
   ```

   Review existing files before overwriting them if this machine already has
   custom agents, commands, or skills. Reload OpenCode after copying (the
   command palette's "Reload configuration" action, or restart the TUI).

3. Authenticate Context7 on this machine if needed. The bundle keeps the remote
   MCP entry `context7` at `https://mcp.context7.com/mcp`; OAuth state is not
   copied between machines:

   ```powershell
   opencode mcp list
   # Only if Context7 requires authentication or opencode mcp list reports it
   opencode mcp auth context7
   ```

   `opencode mcp list --standalone` reports "No MCP servers configured" and is
   not the live check; use plain `opencode mcp list`.

4. Leave the top-level `"shell"` setting unset unless you need to pin a shell.
   With it unset, OpenCode auto-selects in this order: `pwsh`, PowerShell
   (`powershell`), Git Bash, then `%COMSPEC%` (`cmd.exe`). To pin one explicitly,
   add a top-level setting to the installed `opencode.jsonc`, for example
   `"shell": "pwsh"` (or a full executable path). `verify.ps1` reports whether
   auto-selection or an explicit shell is configured.

`worktree.directory` is `~/.local/share/opencode/worktrees`. OpenCode expands
the leading `~/` on Windows as well, so this path works as written and keeps
new agent worktrees out of project checkouts.

## Test and verify on Windows

Run the read-only verifier from the repository checkout after applying the
bundle and reloading OpenCode. It runs the Windows-side smoke tests and
verification checks without administrator privileges and without editing
configuration:

```powershell
powershell -NoProfile -ExecutionPolicy Bypass -File tools\opencode\windows\verify.ps1
```

With PowerShell 7:

```powershell
pwsh -NoProfile -File tools\opencode\windows\verify.ps1
```

Options:

- `-OpenCode <path>` verifies a specific `opencode` executable.
- `-SkipMcp` skips the live `opencode mcp list` check (for example, offline runs).

The verifier checks that:

- `opencode` resolves and reports OpenCode V2.
- `opencode debug paths` identifies the config directory and `opencode.jsonc`
  is present with no conflicting `opencode.json`.
- `AGENTS.md`, the five payload agents, four commands, and four skills are
  installed; when the repository `payload/` is next to this folder, the static
  files match its SHA-256 hashes.
- `opencode debug config --standalone` loads the managed `opencode.jsonc` with
  the expected free-tier models, settings, worktree path, Context7 MCP entry,
  provider allowlist, and hard-deny policy/permission rules.
- `opencode debug agents --standalone` renders the expected effective models
  and permissions for all roles, including recursive-delete, elevation, secret
  path, subagent, git push/force-push, and `.env` handling.
- `opencode models --standalone` contains the pinned free-tier model IDs.
- Plain `opencode mcp list` reports `context7` (a warning, not a failure, if it
  is not yet connected).

## Profiles and models

This bundle is pinned to `free-tier`:

- Root model: `opencode/deepseek-v4.1-flash-free`.
- `build`, `plan`, `explore`, `general`, `title`, `summary`, `compaction`,
  `orchestrator`: `opencode/deepseek-v4.1-flash-free#max`.
- `architect`: `opencode/subq-savant-1.4-free#high`.
- `implementer`: `opencode/flint-v1.1-free`.
- `tester`: `opencode/nemotron-3.5-lightning-free`.
- `reviewer`: `opencode/big-pickle`.

Provider policy denies every provider first, then allows `opencode` and
`ollama`. Ollama is a manual offline fallback only and is never assigned to a
role. `models.env` is not read by OpenCode at runtime.

A paid profile such as `claude` requires explicit approval and prior
verification of its provider, model IDs, variants, and authentication on the
target Windows machine (`opencode models --standalone`). Edit the installed
`opencode.jsonc` directly after that approval; `configure.sh` does not manage
Windows. `verify.ps1` verifies the shipped free-tier baseline and will flag
changes made for another profile, so review any paid-profile edit separately.

## Safety notes

- Destructive PowerShell and `cmd` operations are hard-denied in both policies
  and permissions, including recursive `Remove-Item`/`rd`/`del`/`rmdir` forms,
  wrapper or call-operator forms, disk tools (`Format-Volume`, `Clear-Disk`,
  `diskpart`), power commands, elevation (`Start-Process ... -Verb RunAs`,
  `runas`), `.NET` file/directory deletion, and scheduled-task/service changes.
- Secret reads and edits are denied for SSH, AWS, Azure, GPG, GitHub CLI
  (`AppData\Roaming\GitHub CLI`, `AppData\Local\GitHub CLI`), kube/docker
  configs, `.npmrc`, `.git-credentials`, `.netrc`, `.pypirc`, and certificate or
  private-key files (`.pem`, `.key`, `.pfx`, `.p12`, `.ppk`). External directory
  access still asks by default.
- Ask the user to run denied commands outside OpenCode if they are genuinely
  needed.
