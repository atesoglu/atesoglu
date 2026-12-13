#!/usr/bin/env bash
# Remove the containers and network but keep all data volumes.
set -euo pipefail

SCRIPT_DIR="$(cd -- "$(dirname -- "$(readlink -f -- "${BASH_SOURCE[0]}")")" && pwd -P)"
# shellcheck source-path=SCRIPTDIR
# shellcheck source=../lib/stack.sh
source "$SCRIPT_DIR/../lib/stack.sh"

require_podman

echo "🛑 Removing containers and network (volumes are kept)..."
remove_stack_containers
if ! remove_stack_network; then
    die "Could not remove network $STACK_NETWORK (still in use?)."
fi

echo "✅ Containers and network removed. Volumes are intact."
