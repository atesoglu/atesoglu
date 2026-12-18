# OpenCode harness

This directory contains a replayable, config-only OpenCode setup. It is split
from provisioning on purpose:

- `configure.sh` writes only OpenCode config, agents, commands, skills,
  `AGENTS.md`, and the MCP entry. It does not install packages, edit `PATH` or
  shell startup files, or perform authentication.
- [`../provision/provision.sh`](../provision/provision.sh) owns OS packages,
  OpenCode and toolchain installation, `PATH`, and auth. Both it and
  `configure.sh --doctor` read `../provision/requirements.tsv`.

Model routing is profile-driven. `free-tier` is the default and uses free
OpenCode models. `claude` is a scaffold for paid Anthropic models. The active
profile determines both the role models and the rendered provider allowlist.
Local `ollama` is allowed in `free-tier` only for manual offline fallback and is
never assigned to a role.

## Quick start

```bash
# Apply the default free-tier profile
make opencode-configure

# Switch this machine to the claude scaffold (verify its model IDs first)
tools/opencode/configure.sh --profile claude

# Switch back to the free tier
tools/opencode/configure.sh --profile free-tier

# Check for drift without writing
make opencode-check

# Report dependencies, model availability, permissions, and MCP status
make opencode-doctor
```

Equivalent direct commands:

```bash
tools/opencode/configure.sh
tools/opencode/configure.sh --check
tools/opencode/configure.sh --doctor
```

Useful options:

```text
--profile NAME  select free-tier or claude (default: OPENCODE_PROFILE, then recorded, then free-tier)
--dry-run       print actions, change nothing
--force         back up and replace unmanaged/foreign files
--link          symlink static payload files for development
--uninstall     remove only unchanged managed files
--yes           non-interactive; skip apply and paid-profile confirmations
--strict        warnings become failures
```

`opencode.jsonc` is always rendered as a regular file, even with `--link`,
because it contains resolved model IDs and the profile's provider policy. Static
files (agents, commands, skills, and the global `AGENTS.md`) are symlinked in
link mode.

OpenCode watches config files and reloads them live. If a newly added agent,
command, or skill does not appear, run the "Reload configuration" action from
the command palette (`Ctrl+P`), or restart the TUI.

The installer refuses to overwrite unmanaged files unless `--force` is set. An
existing `opencode.json` is treated as a conflicting config slot; `--force`
backs it up and removes it before installing `opencode.jsonc`.

## Profiles and models

`models.env` is the single source of truth. Each profile block defines:

- `ALLOWED_PROVIDERS` — providers the profile may use. The rendered policy denies
  every provider first, then allows only these providers.
- `ALLOW_PAID` — `no` requires every role candidate to use a provider listed in
  `FREE_PROVIDERS`; `yes` allows paid providers and makes `--doctor` report their
  models.dev list price instead of failing.
- `MANUAL_ONLY_PROVIDERS` — providers that are never valid role candidates.
  `ollama` is manual-only; only the `free-tier` profile allows it at all.
- Role maps: `BUILD`, `ORCHESTRATOR`, `ARCHITECT`, `IMPLEMENTER`, `TESTER`,
  `REVIEWER`, `FAST`, and `VISION`.

`free-tier` is the default. `claude` is a scaffold: verify its provider, model
IDs, variants, auth, and image support with `opencode models --standalone` on the
target host before applying it. A company gateway may use different IDs; keep
those in an untracked replacement file and point `ATESOGLU_OPENCODE_MODELS` at
it.

Every candidate must use an allowed provider. A trailing `#variant` is kept on
agent models and stripped from the root model. At apply time, `configure.sh`
runs `opencode models --standalone` and selects the first candidate whose base
ID is available. If the catalog is unavailable, it writes the primary and warns.
If the catalog is available but none of a role's candidates exist, it aborts.

Profile selection precedence is `--profile`, then `OPENCODE_PROFILE`, then the
recorded profile in managed state, then `free-tier`. `--check` and `--doctor` use
the recorded profile by default; `--uninstall` removes the recorded profile state
along with managed files. Switching to a profile with `ALLOW_PAID=yes` requires
confirmation unless `--yes` is passed. Re-applying the previous profile is the
rollback; replaced files are also backed up under the state directory.

`--doctor` checks role models and the rendered provider policy against the active
profile, and reports models.dev variants and costs when `curl` and network access
are available. It also reads the shared provisioning contract at
`../provision/requirements.tsv` for the dependency report. Free-only profiles
fail on nonzero cost; paid profiles report the list price. Unknown cost data
warns instead of failing.
`tests/model-variants.sh [--profile NAME]` is the developer check for the same
clean-catalog data.

`ATESOGLU_OPENCODE_CATALOG` can point at a newline-delimited model list. It
bypasses `opencode models` and exists so tests can pin availability; production
runs should leave it unset.

## Managed configuration

`payload/opencode.jsonc.tmpl` is the source of truth for the rendered config. It
keeps the harness focused:

- Sharing is disabled and updates notify instead of applying automatically.
- New worktrees go under `~/.local/share/opencode/worktrees`. OpenCode appends
  the requested or generated name; existing worktrees are not moved. The parent
  is shared by all projects, so use a distinct name per worktree.
- The formatter is enabled and `lsp` is explicitly disabled. V2 diagnostics are
  CLI-based; see the diagnostics note below.
- Tool output is capped at 1,200 lines and 32 KiB. Compaction keeps 20,000
  tokens with a 20% buffer, todos are enabled, and subagent depth is set to 1.
- The provider allowlist is rendered from the active profile. The destructive
  command, secret-file, and external-directory policies are fixed in the
  template.
- Context7 is the only MCP server.

## Usage and cost

`opencode stats` summarizes local usage: sessions, steps, tokens, cache hits,
tool reliability, and cost. The JSON form is suitable for scripts:

```bash
opencode stats --all --full --limit 20
opencode stats --days 30 --json
```

Free-tier runs normally report zero cost because every allowed provider is
free. Paid profiles report the provider's list cost.

## Managed state

- State: `${XDG_STATE_HOME:-$HOME/.local/state}/atesoglu-opencode/`
- Manifest: `<state>/manifest.tsv`
- Active profile: `<state>/profile`
- Backups: `<state>/backups/<UTC timestamp>/`

The manifest records each managed path, content hash, source, mode, and link
target. `--check` compares the desired rendered payload with the installed files
and reports missing, changed, foreign, stale, and profile-state entries.
`--uninstall` removes only unchanged managed files; modified files are skipped
unless `--force` is used. The recorded profile is removed when no managed files
remain. An existing install with no profile file is treated as `free-tier`.

`service.json`, auth data, sessions, logs, and the OpenCode database are never
touched. Do not hand-edit installed files; change `payload/` and re-apply.

## Layout

```text
tools/opencode/
├── configure.sh
├── models.env
├── lib/
├── payload/
│   ├── opencode.jsonc.tmpl
│   ├── AGENTS.md
│   ├── agents/
│   ├── commands/
│   └── skills/
├── windows/
│   ├── README.md
│   ├── opencode.jsonc
│   ├── AGENTS.md
│   └── verify.ps1
└── tests/
```

The installed global config normally lives at `~/.config/opencode/`. The
installer resolves the real path with `opencode debug paths`, so `XDG_CONFIG_HOME`
and `OPENCODE_CONFIG_DIR` are respected.

`windows/` is a copy-and-adapt bundle for native Windows OpenCode V2 installs.
It is not installed by `configure.sh`; it reuses `payload/agents`,
`payload/commands`, and `payload/skills`, and ships its own Windows-adapted
`opencode.jsonc`, `AGENTS.md`, and read-only `verify.ps1`. See
[`windows/README.md`](windows/README.md) for apply and verification steps.

## Verification

```bash
bash -n tools/opencode/configure.sh tools/opencode/lib/*.sh tools/opencode/tests/*.sh
shellcheck -x tools/opencode/configure.sh tools/opencode/lib/*.sh tools/opencode/tests/*.sh
shfmt -d tools/opencode/configure.sh tools/opencode/lib/*.sh tools/opencode/tests/*.sh
tools/opencode/tests/smoke.sh
tools/opencode/tests/model-variants.sh --profile free-tier
```

`smoke.sh` runs isolated installs in temporary homes, including profile
switching, provider-policy rejection, and paid-profile confirmation. It never
writes to the real OpenCode config, and it pins `tests/fixtures/catalog.txt`
through `ATESOGLU_OPENCODE_CATALOG` so catalog changes cannot make idempotence
checks flaky. `model-variants.sh` needs `curl` and network access. The Make
wrappers are `make opencode-test` for the smoke tests and `make opencode-check`
for drift against the installed config.

## Diagnostics

OpenCode V2 does not run language servers. Diagnostics are CLI-based (`go vet`,
`dotnet build`, `shellcheck`, `tsc --noEmit`, `cargo clippy`, and so on). LSPs
belong to the editor/IDE or a separately reviewed plugin.
