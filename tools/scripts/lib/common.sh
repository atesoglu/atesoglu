#!/usr/bin/env bash
# Helpers shared by the libraries under tools/scripts/lib. Sourced, never run.

# shellcheck disable=SC2034  # consumed by the libraries and scripts that source this file
REPO_ROOT="$(cd -- "$(dirname -- "$(readlink -f -- "${BASH_SOURCE[0]}")")/../../.." && pwd -P)"

die() {
    printf '❌ %s\n' "$1" >&2
    exit 1
}
