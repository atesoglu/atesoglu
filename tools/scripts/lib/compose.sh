#!/usr/bin/env bash
# Resolves a Compose v2 front-end into the COMPOSE array, and the shared file and
# project flags into COMPOSE_ARGS. Sourced by the scripts under tools/scripts/.
#
# podman-compose is deliberately unsupported. Podman users can point the
# standalone docker-compose binary at the rootless Podman API socket; Docker
# users can use the Docker Compose v2 plugin. No Docker Engine is required for
# the Podman path.

# shellcheck disable=SC2034  # consumed by the scripts that source this file
COMPOSE_ARGS=(
    -f tools/containers/compose.observability.yaml
    -f tools/containers/compose.database.yaml
    --project-directory tools/containers
    -p dev-resources
)

die() {
    printf '❌ %s\n' "$1" >&2
    exit 1
}

# Points the Compose front-end at the rootless Podman API socket when available.
# An explicit DOCKER_HOST wins, which keeps the Docker-on-Windows path working.
use_podman_socket_if_available() {
    local sock="${XDG_RUNTIME_DIR:-/run/user/$(id -u)}/podman/podman.sock"
    if [ -z "${DOCKER_HOST:-}" ] && [ -S "$sock" ]; then
        export DOCKER_HOST="unix://${sock}"
    fi
}

# Fails early with an actionable message when the stack needs a daemon but the
# rootless Podman API socket is not running.
require_runtime() {
    local sock="${XDG_RUNTIME_DIR:-/run/user/$(id -u)}/podman/podman.sock"
    if [ -n "${DOCKER_HOST:-}" ] || [ -S "$sock" ]; then
        return
    fi
    if command -v podman >/dev/null 2>&1 && ! command -v docker >/dev/null 2>&1; then
        die "Podman API socket not found at ${sock}.
   Start it with:    systemctl --user start podman.socket
   Persist it with:  systemctl --user enable podman.socket"
    fi
}

compose_major_version() {
    "$@" version --short 2>/dev/null | sed 's/^v//' | cut -d. -f1
}

is_compose_v2() {
    local major
    major="$(compose_major_version "$@")"
    [ -n "$major" ] && [ "$major" -ge 2 ] 2>/dev/null
}

resolve_compose() {
    if command -v docker-compose >/dev/null 2>&1 && is_compose_v2 docker-compose; then
        use_podman_socket_if_available
        COMPOSE=(docker-compose)
        return
    fi

    if command -v docker >/dev/null 2>&1 && is_compose_v2 docker compose; then
        use_podman_socket_if_available
        COMPOSE=(docker compose)
        return
    fi

    die "No Compose v2 front-end found.
   Podman: install the standalone docker-compose binary (one static file; no
   Docker Engine needed):
       https://github.com/docker/compose/releases
   Then start the rootless Podman socket:
       systemctl --user start podman.socket
       systemctl --user enable podman.socket
   Docker: install Docker Compose v2 and use 'docker compose'.
   podman-compose is intentionally not supported."
}

compose() {
    "${COMPOSE[@]}" "${COMPOSE_ARGS[@]}" --env-file "${COMPOSE_ENV_FILE:-.env}" "$@"
}

# Chooses the container CLI used by the non-Compose helpers. Set
# CONTAINER_RUNTIME=docker on a machine that runs the stack with Docker.
resolve_container_runtime() {
    if [ -n "${CONTAINER_RUNTIME:-}" ]; then
        case "$CONTAINER_RUNTIME" in
            podman|docker) CONTAINER=("$CONTAINER_RUNTIME") ;;
            *) die "CONTAINER_RUNTIME must be 'podman' or 'docker'." ;;
        esac
        return
    fi

    if command -v podman >/dev/null 2>&1; then
        CONTAINER=(podman)
        return
    fi

    if command -v docker >/dev/null 2>&1; then
        CONTAINER=(docker)
        return
    fi

    die "Neither podman nor docker is installed or on PATH."
}

container_exec() {
    "${CONTAINER[@]}" exec "$@"
}
