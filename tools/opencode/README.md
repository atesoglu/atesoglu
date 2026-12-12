# OpenCode harness

This directory contains a replayable, config-only OpenCode setup. It is split
from provisioning on purpose:

- `configure.sh` writes only OpenCode config, agents, commands, skills,
  `AGENTS.md`, and the MCP entry. It does not install packages, edit `PATH` or
  shell startup files, or perform authentication.
- `provision.sh` is future work. It will own OS packages, OpenCode and toolchain
  installation, `PATH`, and auth. It will read `requirements.tsv`.

The setup uses free OpenCode models only. A hard provider policy denies every
provider except `opencode`; local `ollama` is allowed only for manual offline
fallback and is not assigned to any role.

## Quick start

```bash
# Apply to the global OpenCode config directory
make opencode-configure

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
--dry-run     print actions, change nothing
--force       back up and replace unmanaged/foreign files
--link        symlink static payload files for development
--uninstall   remove only unchanged managed files
--yes         non-interactive
--strict      warnings become failures
```

`opencode.jsonc` is always rendered as a regular file, even with `--link`,
because it contains resolved model IDs. Static files (agents, commands, skills,
and the global `AGENTS.md`) are symlinked in link mode.

OpenCode watches config files and reloads them live. If a newly added agent,
command, or skill does not appear, run the "Reload configuration" action from
the command palette (`Ctrl+P`), or restart the TUI.

The installer refuses to overwrite unmanaged files unless `--force` is set. An
existing `opencode.json` is treated as a conflicting config slot; `--force`
backs it up and removes it before installing `opencode.jsonc`.

## Models

`models.env` is the single source of truth for role models. Every candidate must
start with `opencode/`, and the resolver only selects candidates listed there.
A trailing `#variant` is kept on agent models and stripped from the root model.

At apply time, `configure.sh` runs `opencode models --standalone` and selects
the first candidate whose base ID is available. If the catalog is unavailable,
it writes the primary and warns. If the catalog is available but none of a
role's candidates exist, it aborts.

`--doctor` checks the pinned variants and zero cost against `models.dev` when
`curl` and network access are available. `tests/model-variants.sh` is the
developer check for the same catalog data.

`ATESOGLU_OPENCODE_CATALOG` can point at a newline-delimited model list. It
bypasses `opencode models` and exists so tests can pin availability; production
runs should leave it unset.

## Managed state

- State: `${XDG_STATE_HOME:-$HOME/.local/state}/atesoglu-opencode/`
- Manifest: `<state>/manifest.tsv`
- Backups: `<state>/backups/<UTC timestamp>/`

The manifest records each managed path, content hash, source, mode, and link
target. `--check` compares the desired rendered payload with the installed
files and reports missing, changed, foreign, and stale entries. `--uninstall`
removes only unchanged managed files; modified files are skipped unless
`--force` is used.

`service.json`, auth data, sessions, logs, and the OpenCode database are never
touched. Do not hand-edit installed files; change `payload/` and re-apply.

## Layout

```text
tools/opencode/
├── configure.sh
├── requirements.tsv
├── models.env
├── lib/
├── payload/
│   ├── opencode.jsonc.tmpl
│   ├── AGENTS.md
│   ├── agents/
│   ├── commands/
│   └── skills/
└── tests/
```

The installed global config normally lives at `~/.config/opencode/`. The
installer resolves the real path with `opencode debug paths`, so `XDG_CONFIG_HOME`
and `OPENCODE_CONFIG_DIR` are respected.

## Verification

```bash
bash -n tools/opencode/configure.sh tools/opencode/lib/*.sh tools/opencode/tests/*.sh
shellcheck -x tools/opencode/configure.sh tools/opencode/lib/*.sh tools/opencode/tests/*.sh
shfmt -d tools/opencode/configure.sh tools/opencode/lib/*.sh tools/opencode/tests/*.sh
tools/opencode/tests/smoke.sh
tools/opencode/tests/model-variants.sh
```

`smoke.sh` runs isolated installs in temporary homes. It never writes to the
real OpenCode config, and it pins `tests/fixtures/catalog.txt` through
`ATESOGLU_OPENCODE_CATALOG` so catalog changes cannot make idempotence checks
flaky. `model-variants.sh` needs `curl` and network access.

OpenCode V2 does not run language servers. Diagnostics are CLI-based (`go vet`,
`dotnet build`, `shellcheck`, `tsc --noEmit`, `cargo clippy`, and so on). LSPs
belong to the editor/IDE or a separately reviewed plugin.
