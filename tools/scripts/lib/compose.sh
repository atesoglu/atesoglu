#!/usr/bin/env bash
# Optional Compose v2 fallback. Resolves a front-end into the COMPOSE array and
# the shared file and project flags into COMPOSE_ARGS.
#
# The default stack path is plain podman run (see tools/scripts/lib/stack.sh).
# podman-compose, docker-compose, and docker compose remain optional side notes
# for people who explicitly want to use the Compose files. The default path
# does not need Compose, a Compose package, or the Podman API socket.

# shellcheck source-path=SCRIPTDIR
_LIB_DIR="$(cd -- "$(dirname -- "$(readlink -f -- "${BASH_SOURCE[0]}")")" && pwd -P)"
# shellcheck source=common.sh
source "$_LIB_DIR/common.sh"
unset _LIB_DIR

# shellcheck disable=SC2034  # consumed by the scripts that source this file
COMPOSE_ARGS=(
    -f "$REPO_ROOT/tools/containers/compose.observability.yaml"
    -f "$REPO_ROOT/tools/containers/compose.database.yaml"
    --project-directory "$REPO_ROOT/tools/containers"
    -p dev-resources
)

# Points the Compose front-end at the rootless Podman API socket when available.
# An explicit DOCKER_HOST wins, which keeps the Docker-on-Windows path working.
use_podman_socket_if_available() {
    local sock="${XDG_RUNTIME_DIR:-/run/user/$(id -u)}/podman/podman.sock"
    if [ -z "${DOCKER_HOST:-}" ] && [ -S "$sock" ]; then
        export DOCKER_HOST="unix://${sock}"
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
   The default 'make up' path does not need Compose. This check is for the
   optional Compose fallback.
   Docker: install Docker Compose v2 and use 'docker compose'.
   Podman: install the standalone docker-compose binary (one static file; no
   Docker Engine needed):
       https://github.com/docker/compose/releases
   Then start the rootless Podman socket if you use that fallback:
       systemctl --user start podman.socket
       systemctl --user enable podman.socket
   podman-compose can start the files for basic use, but it may not honour the
   health-gated startup that the pure-Podman path provides."
}

compose() {
    "${COMPOSE[@]}" "${COMPOSE_ARGS[@]}" --env-file "${COMPOSE_ENV_FILE:-$REPO_ROOT/.env}" "$@"
}
