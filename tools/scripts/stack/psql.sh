#!/usr/bin/env bash
# Usage: tools/scripts/stack/psql.sh [psql args ...]
set -euo pipefail

SCRIPT_DIR="$(cd -- "$(dirname -- "$(readlink -f -- "${BASH_SOURCE[0]}")")" && pwd -P)"
# shellcheck source-path=SCRIPTDIR
# shellcheck source=../lib/env.sh
source "$SCRIPT_DIR/../lib/env.sh"
# shellcheck source-path=SCRIPTDIR
# shellcheck source=../lib/stack.sh
source "$SCRIPT_DIR/../lib/stack.sh"
load_env
resolve_container_runtime

exec "${CONTAINER[@]}" exec -it "$POSTGRES_CONTAINER" \
    psql -U "${POSTGRES_USER:?}" -d "${POSTGRES_DB:?}" "$@"
