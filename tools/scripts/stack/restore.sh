#!/usr/bin/env bash
# Usage: tools/scripts/stack/restore.sh <dump-file>
set -euo pipefail

[ $# -eq 1 ] || {
    echo "usage: tools/scripts/stack/restore.sh <dump-file>" >&2
    exit 1
}

# Resolved before sourcing, so a path relative to the caller's cwd still works.
src="$(readlink -f "$1")"
[ -f "$src" ] || {
    echo "❌ No such file: $1" >&2
    exit 1
}

SCRIPT_DIR="$(cd -- "$(dirname -- "$(readlink -f -- "${BASH_SOURCE[0]}")")" && pwd -P)"
# shellcheck source-path=SCRIPTDIR
# shellcheck source=../lib/env.sh
source "$SCRIPT_DIR/../lib/env.sh"
# shellcheck source-path=SCRIPTDIR
# shellcheck source=../lib/stack.sh
source "$SCRIPT_DIR/../lib/stack.sh"
load_env
resolve_container_runtime

echo "⚠️  Restoring into '${POSTGRES_DB:?}'. Existing objects will be dropped."
container_exec -i "$POSTGRES_CONTAINER" \
    pg_restore -U "${POSTGRES_USER:?}" -d "${POSTGRES_DB:?}" --clean --if-exists <"$src"

echo "✅ Restored from $1"
