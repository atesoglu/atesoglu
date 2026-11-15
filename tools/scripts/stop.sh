#!/usr/bin/env bash
# Remove the containers and network but keep all data volumes.
set -euo pipefail

cd "$(dirname "$(readlink -f "$0")")/../.."
# shellcheck source=tools/scripts/lib/stack.sh
source tools/scripts/lib/stack.sh

require_podman

echo "🛑 Removing containers and network (volumes are kept)..."
remove_stack_containers
if ! remove_stack_network; then
    die "Could not remove network $STACK_NETWORK (still in use?)."
fi

echo "✅ Containers and network removed. Volumes are intact."
