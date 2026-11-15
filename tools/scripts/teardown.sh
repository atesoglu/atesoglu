#!/usr/bin/env bash
set -euo pipefail

cd "$(dirname "$(readlink -f "$0")")/../.."
# shellcheck source=tools/scripts/lib/stack.sh
source tools/scripts/lib/stack.sh

require_podman

echo "🧹 Stopping containers and DELETING all volumes (Postgres, Redis, Elasticsearch)..."
remove_stack_containers

failed=0
if ! remove_stack_network; then
    printf '⚠️  Could not remove network %s (still in use?).\n' "$STACK_NETWORK" >&2
    failed=1
fi

for volume in "${STACK_VOLUMES[@]}"; do
    if podman volume exists "$volume" >/dev/null 2>&1; then
        if ! podman volume rm "$volume" >/dev/null 2>&1; then
            printf '⚠️  Could not remove volume %s (still in use?).\n' "$volume" >&2
            failed=1
        fi
    fi
done

if [ "$failed" -ne 0 ]; then
    die "Teardown finished with warnings. Some resources are still in use."
fi

echo "✅ Teardown complete. All persisted data has been destroyed."
