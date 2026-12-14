# Scripts

Bash utilities for the local container stack, repository maintenance, and
filesystem cleanup. The stack helpers resolve the repository root themselves,
so they work from any directory.

## Layout

```text
tools/scripts/
├── lib/          # sourced helpers: common.sh, env.sh, stack.sh, compose.sh
├── stack/        # local container stack
├── repos/        # repository inventory and pulls
└── files/        # filesystem cleanup
```

Machine setup is owned by [`tools/provision/`](../provision/README.md). It
installs the dependencies and adds `stack/`, `repos/`, and `files/` to the
managed `PATH` block; `lib/` is sourced, not registered.

## Index

| Script | Purpose |
|--------|---------|
| **`stack/`** | |
| `start.sh` | Seed `.env`, create the network and volumes, start containers, wait for health, configure Kibana |
| `stop.sh` | Remove containers and network; keeps all volumes |
| `teardown.sh` | Remove containers, network, and volumes — **deletes all data** |
| `status.sh` | Show container state, health, and ports |
| `logs.sh` | Follow logs, optionally filtered by service |
| `psql.sh` | Interactive `psql` in the Postgres container |
| `backup.sh` | `pg_dump -Fc` into the git-ignored `backups/` directory |
| `restore.sh` | Restore a dump; drops existing objects |
| `config.sh` | Validate the optional Compose files against `.env-sample` |
| **`repos/`** | |
| `git-over-here.sh` | Fast-forward pull every Git repository in the current directory |
| `list-all-repos.sh` | Print Azure DevOps SSH clone commands; does not clone |
| **`files/`** | |
| `clean-dotnet.sh` | Delete `bin/` and `obj/` beside `*.*proj` files |

Filename tidying is no longer a shell script. Use the Go
[`rename`](../go/README.md) tool instead:

```bash
make tools-install
rename -dry-run -strip SANET.ST ~/Documents
```

## Conventions

- Bash 4+, `set -euo pipefail`, and ShellCheck- and shfmt-clean under `make lint`.
- Stack scripts source `lib/env.sh` and `lib/stack.sh` through `SCRIPT_DIR` and
  never change the caller's working directory.
- Files under `lib/` are sourced, not executed, and have no executable bit.
- The destructive path stays explicit: `stop.sh` keeps volumes, `teardown.sh`
  deletes them. The OpenCode policy hard-denies the teardown script.
- `make` targets are the normal entry points; the root Makefile maps them to
  the scripts in `stack/`.

## Container stack

```bash
make up        # Start the stack and wait for health
make status
make logs
make psql
make backup    # Dump Postgres into backups/
make stop      # Remove containers and network, keep volumes
make down      # Remove everything, including volumes
```

To follow selected services directly:

```bash
tools/scripts/stack/logs.sh postgres kibana
```

See [tools/containers/README.md](../containers/README.md) for service
addresses, environment variables, and the optional Compose fallback.

## Azure DevOps repository inventory

`list-all-repos.sh` lists SSH `git clone` commands for every Azure DevOps Git
repository your signed-in account can access in an organization. It only
prints commands; it does not clone repositories or change local files.

### Prerequisites

1. Azure CLI (`az`).
2. The Azure DevOps CLI extension.
3. Python 3 (used to URL-encode project and repository names).
4. Permission to view the relevant projects and repositories.
5. Git and an SSH key configured in Azure DevOps, if you intend to run the
   generated clone commands.

```bash
az extension add --name azure-devops
az login
```

### Run

Pass the organization identifier from its URL. For
`https://dev.azure.com/contoso`, use `contoso`:

```bash
tools/scripts/repos/list-all-repos.sh contoso
```

The output looks like:

```bash
git clone git@ssh.dev.azure.com:v3/contoso/Platform/api-service
git clone git@ssh.dev.azure.com:v3/contoso/Shared%20Libraries/logging
```

Save the commands instead of displaying them:

```bash
tools/scripts/repos/list-all-repos.sh contoso > clone-commands.txt
```

Diagnostics go to stderr, so the file contains only clone commands. Review the
file before running it, then execute it from the directory where the
repositories should be created:

```bash
bash clone-commands.txt
```

Each command creates a directory for its repository in the current working
directory. Repositories with the same name in different projects collide, so
run them in separate directories or edit the commands first.

### Authentication

- `az login` authenticates project and repository discovery.
- SSH cloning uses a separate authentication path; configure the key in Azure
  DevOps and test it before running the generated commands.
- The script does not use or store a Personal Access Token.
- Only projects and repositories visible to your identity are listed.

### Troubleshooting

- **`az: command not found`** — install Azure CLI and put it on `PATH`.
- **Azure DevOps command missing** — run `az extension add --name azure-devops`.
- **Project listing fails** — run `az login` and check organization access.
- **Repository listing fails for one project** — check permissions; the script
  warns and continues with the remaining projects.
- **SSH clone fails** — check the SSH key setup and test authentication with
  Azure DevOps.
