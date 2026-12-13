#!/usr/bin/env bash
# Dumps the Postgres database into ./backups. Useful because teardown.sh destroys volumes.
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

mkdir -p "$REPO_ROOT/backups"
out="$REPO_ROOT/backups/${POSTGRES_DB:?}-$(date +%Y%m%d-%H%M%S).dump"
container_exec "$POSTGRES_CONTAINER" pg_dump -U "${POSTGRES_USER:?}" -d "${POSTGRES_DB:?}" -Fc >"$out"

echo "✅ Wrote $out"
