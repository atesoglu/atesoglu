#!/usr/bin/env bash
# Dumps the Postgres database into ./backups. Useful because teardown.sh destroys volumes.
set -euo pipefail

cd "$(dirname "$(readlink -f "$0")")/../.."
# shellcheck source=tools/scripts/lib/env.sh
source tools/scripts/lib/env.sh
# shellcheck source=tools/scripts/lib/compose.sh
source tools/scripts/lib/compose.sh
load_env
resolve_container_runtime

mkdir -p backups
out="backups/${POSTGRES_DB:?}-$(date +%Y%m%d-%H%M%S).dump"
container_exec postgres-db pg_dump -U "${POSTGRES_USER:?}" -d "${POSTGRES_DB:?}" -Fc >"$out"

echo "✅ Wrote $out"
