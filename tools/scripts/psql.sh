#!/usr/bin/env bash
# Usage: tools/scripts/psql.sh [psql args ...]
set -euo pipefail

cd "$(dirname "$(readlink -f "$0")")/../.."
# shellcheck source=tools/scripts/lib/env.sh
source tools/scripts/lib/env.sh
# shellcheck source=tools/scripts/lib/compose.sh
source tools/scripts/lib/compose.sh
load_env
resolve_container_runtime

exec "${CONTAINER[@]}" exec -it postgres-db \
    psql -U "${POSTGRES_USER:?}" -d "${POSTGRES_DB:?}" "$@"
