#!/usr/bin/env bash
# Usage: tools/scripts/stack/logs.sh [postgres|redis|elasticsearch|kibana ...]
set -euo pipefail

SCRIPT_DIR="$(cd -- "$(dirname -- "$(readlink -f -- "${BASH_SOURCE[0]}")")" && pwd -P)"
# shellcheck source-path=SCRIPTDIR
# shellcheck source=../lib/stack.sh
source "$SCRIPT_DIR/../lib/stack.sh"

require_podman

targets=()
if [ $# -eq 0 ]; then
    targets=("${STACK_CONTAINERS[@]}")
else
    for service in "$@"; do
        case "$service" in
            postgres|postgres-db) target="$POSTGRES_CONTAINER" ;;
            redis|redis-cache) target="$REDIS_CONTAINER" ;;
            elasticsearch|es) target="$ELASTICSEARCH_CONTAINER" ;;
            kibana) target="$KIBANA_CONTAINER" ;;
            *) die "Unknown service '$service'. Use: postgres, redis, elasticsearch, kibana." ;;
        esac
        targets+=("$target")
    done
fi

for target in "${targets[@]}"; do
    podman container exists "$target" >/dev/null 2>&1 \
        || die "Container '$target' is not created. Run 'make up' first."
done

podman logs --follow --tail 100 --names "${targets[@]}"
