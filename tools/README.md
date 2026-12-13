# Tools

Developer tooling: machine provisioning, Go CLI utilities, a Podman-first
container stack, Bash scripts, and the OpenCode harness.

## Structure

```
tools/
├── containers/ # Podman stack definitions + optional Compose files
├── go/         # Go multi-binary CLI module
├── opencode/   # Config-only OpenCode harness
├── provision/  # Fedora-first machine provisioning
└── scripts/    # Bash utilities, grouped by domain
    ├── files/  # Filesystem cleanup
    ├── repos/  # Repository inventory and pulls
    └── stack/  # Local container stack
```

## Quick Start

```bash
# One-time setup: install packages and toolchains, register PATH,
# then apply the OpenCode config
make setup

# Start container stack
make up

# Show available Make targets
make
```

`make setup` runs [`provision/provision.sh --apply`](provision/README.md). It
installs the selected dependency groups, the repository Go CLIs, updates the
managed `PATH` block in `~/.bashrc`, and finishes by running
`tools/opencode/configure.sh`. Run `source ~/.bashrc` in the current shell to
pick up the change. `make provision-check` is the read-only report.

## Go CLI (`tools/go/`)

| Utility | Description |
|---------|-------------|
| `commits` | Fills a date range with empty backdated commits |
| `rename` | Tidies filenames: strips configured prefixes, underscores to spaces |

Provisioning installs the CLIs with `GOBIN` set to the Go binary directory and
puts that directory on the managed `PATH`. To install them directly:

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

Provisioning adds `stack/`, `repos/`, and `files/` to the managed `PATH` block.
`lib/` is sourced, not executed, and is deliberately not registered.

## Related Areas

- [Knowledge Base](../knowledge-base/) — engineering, career, leadership, and interview notes
- [Prompts](../prompts/) — reusable prompts for review, writing, and investigation
