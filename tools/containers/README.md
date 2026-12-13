# Container Stacks

Local development services for this repository:

| Service | Address |
|---------|---------|
| PostgreSQL 18 | `127.0.0.1:5432` |
| Redis 8 | `127.0.0.1:6379` |
| Elasticsearch | `127.0.0.1:9200` |
| Kibana | `127.0.0.1:5601` |

The default path uses plain `podman run` and needs only Podman. The Compose
files are an optional fallback for Docker, Windows, or anyone who explicitly
prefers a Compose front-end.

## Files

| File | Purpose |
|------|---------|
| `compose.database.yaml` | Optional Compose definition for PostgreSQL and Redis |
| `compose.observability.yaml` | Optional Compose definition for Elasticsearch and Kibana |
| `database/init-postgres.sql` | Initial database schema |
| `observability/kibana-setup.sh` | Creates the local Kibana data view |
| `../scripts/lib/stack.sh` | Podman stack definitions and helpers |

## Default: pure Podman

From the repository root:

```bash
make up        # Start the stack, wait for health, configure Kibana
make status
make logs
make psql
make stop      # Remove containers and network, keep volumes
make down      # Stop and DELETE all volumes
```

`make up`:

1. Copies `.env-sample` to `.env` on first run.
2. Creates the `dev-resources_dev-net` Podman network.
3. Creates the project-scoped Podman volumes.
4. Starts the four containers with `podman run`.
5. Waits for their health checks.
6. Creates the Kibana `local-logs` data view.

This path does not use `podman-compose`, `docker-compose`, the Podman API
socket, or `systemctl --user`. No Compose package is required.

To follow only selected services:

```bash
tools/scripts/stack/logs.sh postgres kibana
```

`make stop` removes the containers and network but keeps the volumes, so
`make up` can recreate the containers without losing data. `make down`
destroys the containers, network, and all data volumes; run `make backup`
first if you need the database.

## Configuration

`make up` copies `.env-sample` to `.env` on first run. The stack reads:

- `POSTGRES_USER`, `POSTGRES_PASSWORD`, `POSTGRES_DB`
- `REDIS_PORT`, `REDIS_PASSWORD`
- `ELASTIC_VERSION`

The pure-Podman and Compose paths use the same container names, network, and
project-prefixed volume names:

- Containers: `postgres-db`, `redis-cache`, `elasticsearch`, `kibana`
- Network: `dev-resources_dev-net`
- Volumes: `dev-resources_postgres_data`, `dev-resources_redis_data`,
  `dev-resources_elasticsearch-data`

Run only one path at a time. To switch paths without losing data, use
`make stop` for the pure-Podman path or Compose `down` without `-v`, then start
the other path. `make down` also deletes the volumes.

The PostgreSQL init mount uses `:ro,Z` for SELinux hosts; `Z` is a no-op on
platforms without SELinux. Memory limits are applied with `--memory` in the
pure-Podman path and `mem_limit` in the Compose files.

Image tags live in both `tools/scripts/stack/start.sh` and the Compose files.
Dependabot updates the Compose files, so mirror any version bump in
`start.sh` as well.

If Elasticsearch exits during startup, check the host's `vm.max_map_count`
(set it to at least `262144`) as with any single-node Elasticsearch container.

The `psql`, `backup`, and `restore` helpers use Podman by default and fall back
to Docker. If both runtimes are installed and you started the Compose stack
with Docker, set `CONTAINER_RUNTIME=docker` for those helpers.

If you change `.env` or image tags, run `make stop` and `make up` so the
containers are recreated. Postgres credentials are only applied when the data
volume is first initialized; to change them for an existing database, use
`ALTER USER` or recreate the volume with `make down` (which deletes data).

The `unless-stopped` restart policy is best-effort under rootless Podman;
enable lingering with `loginctl enable-linger "$USER"` if you want containers
to survive logout.

## Optional Compose fallback

The Compose files use standard Compose v2 syntax. Validate them without
starting containers:

```bash
make compose-config
```

Docker and Docker Desktop work without changes:

```bash
docker compose \
  --env-file .env \
  --project-directory tools/containers \
  -f tools/containers/compose.observability.yaml \
  -f tools/containers/compose.database.yaml \
  -p dev-resources up -d --wait
```

For Podman, a standalone `docker-compose` v2 binary pointed at the rootless
Podman API socket is the closest Compose equivalent:

```bash
systemctl --user start podman.socket
systemctl --user enable podman.socket

export DOCKER_HOST="unix://${XDG_RUNTIME_DIR:-/run/user/$(id -u)}/podman/podman.sock"
docker-compose \
  --env-file .env \
  --project-directory tools/containers \
  -f tools/containers/compose.observability.yaml \
  -f tools/containers/compose.database.yaml \
  -p dev-resources up -d --wait
```

`podman-compose` can also start the files for basic use, but it may not honour
the health-gated startup and readiness checks used by the default path:

```bash
cd tools/containers
podman-compose \
  --env-file ../../.env \
  -f compose.observability.yaml \
  -f compose.database.yaml \
  -p dev-resources up -d
```

The default `make up` path remains the recommended Podman workflow.
