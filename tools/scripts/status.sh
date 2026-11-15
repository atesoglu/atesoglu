#!/usr/bin/env bash
set -euo pipefail

cd "$(dirname "$(readlink -f "$0")")/../.."
# shellcheck source=tools/scripts/lib/stack.sh
source tools/scripts/lib/stack.sh

require_podman

printf '%-18s %-12s %-10s %s\n' NAME STATE HEALTH PORTS
for name in "${STACK_CONTAINERS[@]}"; do
    if ! podman container exists "$name" >/dev/null 2>&1; then
        printf '%-18s %-12s %-10s %s\n' "$name" "not created" "-" "-"
        continue
    fi

    state="$(podman inspect --format '{{.State.Status}}' "$name")"
    health="$(podman inspect --format '{{if .State.Health}}{{.State.Health.Status}}{{else}}-{{end}}' "$name")"
    ports="$(podman port "$name" 2>/dev/null | paste -sd, - || true)"
    [ -n "$ports" ] || ports="-"
    printf '%-18s %-12s %-10s %s\n' "$name" "$state" "$health" "$ports"
done
