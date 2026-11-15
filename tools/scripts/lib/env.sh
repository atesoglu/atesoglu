#!/usr/bin/env bash
# Loads .env into the environment. Sourced by the scripts under tools/scripts/.

load_env() {
    [ -f .env ] || {
        printf '❌ %s\n' ".env not found. Run 'make up' first." >&2
        exit 1
    }
    set -a
    # shellcheck disable=SC1091
    source .env
    set +a
}
