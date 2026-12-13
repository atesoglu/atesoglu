#!/usr/bin/env bash
# Shared helpers for tools/opencode/configure.sh and its tests.
#
# This file is sourced, not executed. It deliberately avoids installing
# anything and never edits PATH, shell startup files, or project files.

if [[ -n "${_ATESOGLU_OPENCODE_COMMON_SH:-}" ]]; then
    return 0
fi
_ATESOGLU_OPENCODE_COMMON_SH=1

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

# Exit 2 is reserved for script/usage errors; exit 1 means drift, a missing
# required dependency, or a validation failure.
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

is_valid_profile_name() {
    [[ "$1" =~ ^[a-z0-9][a-z0-9._-]*$ ]]
}

require_cmd() {
    have "$1" || fail "Required command not found: $1"
}

make_temp_dir() {
    local prefix="${1:-atesoglu-opencode}"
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

opencode_version() {
    local output
    output="$(opencode --version 2>/dev/null)" || return 1
    parse_version "$output"
}

resolve_config_dir() {
    local output config_dir
    config_dir=""

    if have opencode; then
        output="$(opencode debug paths 2>/dev/null)" || true
        config_dir="$(awk '$1 == "config" { print $2; exit }' <<<"$output")"
    fi

    if [[ -z "$config_dir" ]]; then
        config_dir="${OPENCODE_CONFIG_DIR:-${XDG_CONFIG_HOME:-$HOME/.config}/opencode}"
        warn "Could not resolve the OpenCode config directory from 'opencode debug paths'; using $config_dir"
    fi

    [[ "$config_dir" == /* ]] || die "OpenCode config directory is not absolute: $config_dir"
    printf '%s\n' "$config_dir"
}

resolve_state_dir() {
    printf '%s\n' "${XDG_STATE_HOME:-$HOME/.local/state}/atesoglu-opencode"
}

check_platform() {
    local os_id=""
    case "$(uname -s)" in
        Linux) ;;
        *) fail "This configuration targets Fedora/Linux. Unsupported platform: $(uname -s)" ;;
    esac

    if [[ -r /etc/os-release ]]; then
        os_id="$(awk -F= '$1 == "ID" { gsub(/"/, "", $2); print $2; exit }' /etc/os-release)"
    fi
    if [[ -n "$os_id" && "$os_id" != "fedora" ]]; then
        info "Fedora is the primary target; continuing on Linux distribution '$os_id'."
    fi
}

ensure_dir() {
    local dir="$1"
    if [[ -e "$dir" && ! -d "$dir" ]]; then
        fail "Path exists but is not a directory: $dir"
    fi
    mkdir -p -- "$dir"
}

is_safe_relative_path() {
    local path="$1"
    [[ -n "$path" ]] || return 1
    [[ "$path" != /* ]] || return 1
    [[ "$path" != *\\* ]] || return 1
    [[ "$path" != *$'\n'* ]] || return 1
    [[ "/$path/" != *"/../"* ]] || return 1
    [[ "/$path/" != *"/./"* ]] || return 1
    return 0
}

copy_atomic() {
    local src="$1"
    local dest="$2"
    local mode="${3:-0644}"
    local dir tmp
    dir="$(dirname -- "$dest")"
    ensure_dir "$dir"
    tmp="$(mktemp "$dir/.atesoglu-opencode.XXXXXX")"
    cp -- "$src" "$tmp"
    chmod "$mode" "$tmp"
    mv -f -- "$tmp" "$dest"
}

symlink_atomic() {
    local target="$1"
    local dest="$2"
    local dir tmp
    dir="$(dirname -- "$dest")"
    ensure_dir "$dir"
    tmp="$(mktemp "$dir/.atesoglu-opencode.XXXXXX")"
    rm -f -- "$tmp"
    ln -s -- "$target" "$tmp"
    mv -f -- "$tmp" "$dest"
}

backup_file() {
    local src="$1"
    local rel="$2"
    local stamp="${3:-}"
    local dest

    [[ -e "$src" || -L "$src" ]] || return 0
    [[ -n "$stamp" ]] || die "backup_file requires a timestamp"
    dest="$BACKUP_DIR/$rel"
    ensure_dir "$(dirname -- "$dest")"
    cp -a -- "$src" "$dest"
}

confirm_apply() {
    local answer
    if (( YES )); then
        return 0
    fi
    if [[ ! -t 0 ]]; then
        # CONFIG_DIR is set by configure.sh before this function runs.
        # shellcheck disable=SC2153
        fail "Refusing to modify $CONFIG_DIR without --yes in a non-interactive shell."
    fi
    printf '%sApply the managed OpenCode configuration to %s? [y/N] %s' "$C_BOLD" "$CONFIG_DIR" "$C_RESET"
    read -r answer
    case "$answer" in
        y | Y | yes | YES | Yes) return 0 ;;
        *) fail "Aborted; no files changed." ;;
    esac
}

strict_warnings() {
    if (( STRICT )) && ((${#WARNINGS[@]} > 0)); then
        fail "--strict: ${#WARNINGS[@]} warning(s) treated as failure."
    fi
}
