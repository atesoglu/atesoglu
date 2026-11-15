# Container Stacks

Portable Compose v2 files for the local development services:

- PostgreSQL 18
- Redis 8
- Elasticsearch
- Kibana

## Files

| File | Purpose |
|------|---------|
| `compose.database.yaml` | PostgreSQL and Redis |
| `compose.observability.yaml` | Elasticsearch and Kibana |
| `database/init-postgres.sql` | Initial database schema |
| `observability/kibana-setup.sh` | Creates the local Kibana data view |

## Running

From the repository root:

```bash
make up        # Start both stacks, wait for health, configure Kibana
make status
make logs
make psql
make down      # Stop and DELETE all volumes
```

The helper scripts pass both files to Compose and use `.env` from the repository root.

To invoke Compose directly:

```bash
docker compose \
  --env-file .env \
  --project-directory tools/containers \
  -f tools/containers/compose.observability.yaml \
  -f tools/containers/compose.database.yaml \
  -p dev-resources up -d --wait
```

## Podman

The scripts do not use `podman-compose`. They use a Compose v2 front-end pointed at the rootless Podman API socket:

```bash
systemctl --user start podman.socket
systemctl --user enable podman.socket
```

Install the standalone [`docker-compose` binary](https://github.com/docker/compose/releases), which is a single static file and does not require Docker Engine. The scripts detect the Podman socket and set `DOCKER_HOST` automatically. If both Podman and Docker are installed and you want the database helpers to use Docker, set `CONTAINER_RUNTIME=docker`.

To keep the socket available after logout or reboot, enable lingering for your user:

```bash
loginctl enable-linger "$USER"
```

## Docker

Docker Desktop and the `docker compose` plugin work without changes. This is the fallback path for Windows machines that cannot run Podman.

## Configuration

`make up` copies `.env-sample` to `.env` on first run. The Compose files read:

- `POSTGRES_USER`, `POSTGRES_PASSWORD`, `POSTGRES_DB`
- `REDIS_PORT`, `REDIS_PASSWORD`
- `ELASTIC_VERSION`

The Compose files use the standard Compose specification. `mem_limit` is used for container memory limits instead of the Swarm-oriented `deploy` block, which some Compose implementations ignore. The PostgreSQL init mount uses `:ro,Z` for SELinux hosts; `Z` is a no-op on platforms without SELinux.
