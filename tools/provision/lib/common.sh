#!/usr/bin/env bash
# shellcheck source-path=SCRIPTDIR
# shellcheck disable=SC2088  # these patterns match a literal ~/ prefix
# Shared helpers for tools/provision/provision.sh and its tests.
#
# This file is sourced, not executed. It never changes the machine by itself.

if [[ -n "${_ATESOGLU_PROVISION_COMMON_SH:-}" ]]; then
    return 0
fi
_ATESOGLU_PROVISION_COMMON_SH=1

if [[ -t 1 && -z "${NO_COLOR:-}" ]]; then
    C_RESET=$'\033[0m'
    C_RED=$'\033[31m'
    C_GREEN=$'\033[32m'
    C_YELLOW=$'\033[33m'
    C_BLUE=$'\033[34m'
    C_BOLD=$'\033[1m'
else
    C_RESET=""
    C_RED=""
    C_GREEN=""
    C_YELLOW=""
    C_BLUE=""
    C_BOLD=""
fi

WARNINGS=()
TMP_DIRS=()
TEMP_DIR=""

log() {
    printf '%s\n' "$*"
}

info() {
    printf '%s%s%s\n' "$C_BLUE" "$*" "$C_RESET"
}

ok() {
    printf '%s✓%s %s\n' "$C_GREEN" "$C_RESET" "$*"
}

warn() {
    WARNINGS+=("$*")
    printf '%s⚠%s %s\n' "$C_YELLOW" "$C_RESET" "$*" >&2
}

err() {
    printf '%s✗%s %s\n' "$C_RED" "$C_RESET" "$*" >&2
}

# Exit 2 is reserved for script/usage errors; exit 1 means a check failed.
die() {
    err "$*"
    exit 2
}

fail() {
    err "$*"
    exit 1
}

cleanup() {
    local dir
    for dir in "${TMP_DIRS[@]:-}"; do
        if [[ -n "$dir" && -d "$dir" ]]; then
            rm -rf -- "$dir"
        fi
    done
}

trap cleanup EXIT

have() {
    command -v "$1" >/dev/null 2>&1
}

require_cmd() {
    have "$1" || fail "Required command not found: $1"
}

make_temp_dir() {
    local prefix="${1:-atesoglu-provision}"
    TEMP_DIR="$(mktemp -d "${TMPDIR:-/tmp}/${prefix}.XXXXXX")"
    TMP_DIRS+=("$TEMP_DIR")
}

sha256_file() {
    sha256sum -- "$1" | awk '{print $1}'
}

version_ge() {
    local have_version="$1"
    local want_version="$2"
    [[ "$have_version" == "$want_version" ]] && return 0
    [[ "$(printf '%s\n%s\n' "$have_version" "$want_version" | sort -V | head -n1)" == "$want_version" ]]
}

parse_version() {
    grep -oE '[0-9]+\.[0-9]+\.[0-9]+' <<<"$1" | head -n1 || true
}

expand_path() {
    local path="$1"
    case "$path" in
    "~") printf '%s\n' "$HOME" ;;
    "~/"*) printf '%s\n' "$HOME/${path#\~/}" ;;
    *) printf '%s\n' "$path" ;;
    esac
}

run() {
    printf '%s+%s %s\n' "$C_BOLD" "$C_RESET" "$*" >&2
    "$@"
}

run_sudo() {
    run "$SUDO" "$@"
}

confirm() {
    local prompt="$1"
    local answer
    if ((ASSUME_YES)); then
        return 0
    fi
    if [[ ! -t 0 ]]; then
        fail "Refusing to continue without --yes in a non-interactive shell."
    fi
    printf '%s%s [y/N] %s' "$C_BOLD" "$prompt" "$C_RESET"
    read -r answer
    case "$answer" in
    y | Y | yes | YES | Yes) return 0 ;;
    *) fail "Aborted; no changes made." ;;
    esac
}

is_true() {
    case "${1:-}" in
    1 | true | TRUE | yes | YES) return 0 ;;
    *) return 1 ;;
    esac
}
