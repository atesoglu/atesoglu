#!/usr/bin/env bash
set -euo pipefail

SCRIPT_DIR="$(cd -- "$(dirname -- "$(readlink -f -- "${BASH_SOURCE[0]}")")" && pwd -P)"
# shellcheck source-path=SCRIPTDIR
# shellcheck source=../lib/stack.sh
source "$SCRIPT_DIR/../lib/stack.sh"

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
