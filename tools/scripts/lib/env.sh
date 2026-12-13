#!/usr/bin/env bash
# Loads the repository .env into the environment. Sourced by the scripts under
# tools/scripts/stack/.

# shellcheck source-path=SCRIPTDIR
_LIB_DIR="$(cd -- "$(dirname -- "$(readlink -f -- "${BASH_SOURCE[0]}")")" && pwd -P)"
# shellcheck source=common.sh
source "$_LIB_DIR/common.sh"
unset _LIB_DIR

load_env() {
    local env_file="$REPO_ROOT/.env"
    [ -f "$env_file" ] || {
        printf '❌ %s\n' "$env_file not found. Run 'make up' first." >&2
        exit 1
    }
    set -a
    # shellcheck disable=SC1090  # $env_file is always $REPO_ROOT/.env
    source "$env_file"
    set +a
}
