# Tools

Developer tooling: Go CLI utilities, a Podman-first container stack, and Bash scripts.

## Structure

```
tools/
├── containers/ # Podman stack definitions + optional Compose files
├── go/         # Go multi-binary CLI module
└── scripts/    # Bash utilities, grouped by domain
    ├── files/  # Filesystem cleanup
    ├── repos/  # Repository inventory and pulls
    └── stack/  # Local container stack
```

## Quick Start

```bash
# One-time setup: install the Go tools and register their PATH entries
tools/scripts/register.sh

# Start container stack
make up

# Show available Make targets
make
```

`register.sh` updates `~/.bashrc` (or `~/.zshrc`) so new shells find
`tools/scripts/{stack,repos,files}` and the installed Go binaries. Run
`source ~/.bashrc` in the current shell to pick up the change.

## Go CLI (`tools/go/`)

| Utility | Description |
|---------|-------------|
| `commits` | Fills a date range with empty backdated commits |
| `rename` | Tidies filenames: strips configured prefixes, underscores to spaces |

The quickest way to set up the CLIs is `tools/scripts/register.sh`, which runs
`make install` and adds the Go binary directory to PATH. To install without
touching your shell startup file:

```bash
make -C tools/go install
```

Run from source instead, from the module directory:

```bash
cd tools/go
go run ./cmd/commits
go run ./cmd/rename
```

See [tools/go/README.md](go/README.md) for details.

## Containers (`tools/containers/`)

Local development stack for Podman, with optional Compose files as a Docker/Windows fallback:

- PostgreSQL 18 — `127.0.0.1:5432`
- Redis 8 — `127.0.0.1:6379`
- Elasticsearch — `127.0.0.1:9200`
- Kibana — `127.0.0.1:5601`

The default path uses plain `podman run`; it does not require `podman-compose`, `docker-compose`, or the Podman API socket. The standard Compose v2 files are kept for Docker, Windows, or anyone who explicitly prefers a Compose front-end.

```bash
make up        # Start the Podman stack, wait for health, configure Kibana
make status    # Show container state, health, and ports
make logs      # Follow logs
make psql      # Interactive psql
make stop      # Remove containers and network, keep volumes
make down      # Stop and DELETE all volumes
```

The optional Compose files can be validated with `make compose-config` when a Compose v2 front-end is installed. See [tools/containers/](containers/) for runtime notes and the fallback commands.

## Scripts (`tools/scripts/`)

Bash utilities grouped by domain. The stack helpers resolve the repository
root themselves, so they work from any directory. See
[tools/scripts/README.md](scripts/README.md) for the full index, conventions,
and the Azure DevOps walkthrough.

| Directory | Scripts | Purpose |
|-----------|---------|---------|
| `stack/` | `start`, `stop`, `teardown`, `status`, `logs`, `psql`, `backup`, `restore`, `config` | Local container stack |
| `repos/` | `git-over-here`, `list-all-repos` | Repository inventory and fast-forward pulls |
| `files/` | `clean-dotnet` | Filesystem cleanup |

`register.sh` installs the Go tools and adds the three script directories to
PATH; run it once per machine.

## Related Areas

- [Knowledge Base](../knowledge-base/) — engineering, career, leadership, and interview notes
- [Prompts](../prompts/) — reusable prompts for review, writing, and investigation
