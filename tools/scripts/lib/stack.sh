#!/usr/bin/env bash
# Podman-first helpers for the local development stack. Sourced by the scripts
# under tools/scripts/stack/.
#
# The Compose files in tools/containers/ are an optional fallback for Docker or
# for users who prefer a Compose front-end.

# shellcheck source-path=SCRIPTDIR
_LIB_DIR="$(cd -- "$(dirname -- "$(readlink -f -- "${BASH_SOURCE[0]}")")" && pwd -P)"
# shellcheck source=common.sh
source "$_LIB_DIR/common.sh"
unset _LIB_DIR

# shellcheck disable=SC2034  # consumed by the scripts that source this file
STACK_NAME="dev-resources"
STACK_NETWORK="dev-resources_dev-net"
STACK_CONTAINERS=(postgres-db redis-cache elasticsearch kibana)
STACK_VOLUMES=(
    dev-resources_postgres_data
    dev-resources_redis_data
    dev-resources_elasticsearch-data
)
export POSTGRES_CONTAINER="postgres-db"
export REDIS_CONTAINER="redis-cache"
export ELASTICSEARCH_CONTAINER="elasticsearch"
export KIBANA_CONTAINER="kibana"
export POSTGRES_VOLUME="dev-resources_postgres_data"
export REDIS_VOLUME="dev-resources_redis_data"
export ELASTICSEARCH_VOLUME="dev-resources_elasticsearch-data"

require_podman() {
    command -v podman >/dev/null 2>&1 \
        || die "podman is not installed or not on PATH.
   The default stack path uses 'podman run'. For Docker, use the optional
   Compose files in tools/containers/."
}

# Chooses the container CLI used by the non-Podman helpers. The default stack
# path is Podman; set CONTAINER_RUNTIME=docker when the Compose fallback is used.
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

ensure_network() {
    if ! podman network exists "$STACK_NETWORK" >/dev/null 2>&1; then
        podman network create "$STACK_NETWORK" >/dev/null
    fi
}

ensure_volumes() {
    local volume
    for volume in "${STACK_VOLUMES[@]}"; do
        if ! podman volume exists "$volume" >/dev/null 2>&1; then
            podman volume create "$volume" >/dev/null
        fi
    done
}

remove_stack_containers() {
    local i name
    for ((i = ${#STACK_CONTAINERS[@]} - 1; i >= 0; i--)); do
        name="${STACK_CONTAINERS[$i]}"
        if podman container exists "$name" >/dev/null 2>&1; then
            podman stop --time 10 "$name" >/dev/null 2>&1 || true
            podman rm -f "$name" >/dev/null
        fi
    done
}

remove_stack_network() {
    if podman network exists "$STACK_NETWORK" >/dev/null 2>&1; then
        podman network rm "$STACK_NETWORK" >/dev/null
    fi
}

start_container() {
    local name="$1"
    shift

    if podman container exists "$name" >/dev/null 2>&1; then
        local state
        state="$(podman inspect --format '{{.State.Status}}' "$name")"
        if [ "$state" != "running" ]; then
            podman start "$name" >/dev/null
        fi
        return 0
    fi

    podman run --detach --name "$name" "$@" >/dev/null
}

wait_for_healthy() {
    local name="$1"
    local timeout="${2:-120}"
    local deadline=$((SECONDS + timeout))
    local state health

    while [ "$SECONDS" -lt "$deadline" ]; do
        state="$(podman inspect --format '{{.State.Status}}' "$name" 2>/dev/null || true)"
        if [ "$state" = "exited" ] || [ "$state" = "dead" ]; then
            podman logs --tail 40 "$name" >&2 || true
            die "$name exited before becoming healthy."
        fi

        health="$(podman inspect --format '{{if .State.Health}}{{.State.Health.Status}}{{else}}none{{end}}' "$name" 2>/dev/null || true)"
        case "$health" in
            healthy) return 0 ;;
            none)
                if [ "$state" = "running" ]; then
                    return 0
                fi
                ;;
            unhealthy)
                podman logs --tail 40 "$name" >&2 || true
                die "$name became unhealthy."
                ;;
        esac

        sleep 2
    done

    podman logs --tail 40 "$name" >&2 || true
    die "Timed out waiting for $name to become healthy."
}
