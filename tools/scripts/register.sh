#!/usr/bin/env bash
# Registers this repository's tool directories on PATH and installs the Go
# CLIs. Safe to run more than once.
# Usage: tools/scripts/register.sh [--rc FILE]
set -euo pipefail

usage() {
    cat <<'USAGE'
Usage: tools/scripts/register.sh [--rc FILE]

Adds tools/scripts/{stack,repos,files} and the Go binary directory to PATH
in a shell startup file, then runs "make install" for the Go tools under
tools/go/cmd.

Options:
  --rc FILE   Startup file to update (default: ~/.bashrc, or ~/.zshrc for zsh).
  -h, --help  Show this help.
USAGE
}

die() {
    printf '❌ %s\n' "$1" >&2
    exit 1
}

rc_file=""
while [ $# -gt 0 ]; do
    case "$1" in
        --rc)
            [ $# -ge 2 ] || {
                usage >&2
                exit 2
            }
            rc_file="$2"
            shift
            ;;
        -h | --help)
            usage
            exit 0
            ;;
        *)
            usage >&2
            printf '❌ Unknown option: %s\n' "$1" >&2
            exit 2
            ;;
    esac
    shift
done

repo_root="$(cd -- "$(dirname -- "$(readlink -f -- "$0")")/../.." && pwd -P)"
scripts_root="$repo_root/tools/scripts"
go_dir="$repo_root/tools/go"

command -v go >/dev/null 2>&1 || die "Go is not installed or not on PATH."
command -v make >/dev/null 2>&1 || die "make is not installed or not on PATH."

if [ -z "$rc_file" ]; then
    case "${SHELL:-}" in
        */zsh) rc_file="$HOME/.zshrc" ;;
        */fish) die "fish is not supported; add the directories under $scripts_root and the Go bin directory to PATH manually." ;;
        *) rc_file="$HOME/.bashrc" ;;
    esac
fi

# Respect GOBIN (environment or "go env -w"); otherwise fall back to GOPATH/bin.
go_bin="$(go env GOBIN)"
if [ -z "$go_bin" ]; then
    gopath="$(go env GOPATH)"
    go_bin="${gopath%%:*}/bin"
fi

mkdir -p -- "$go_bin"
mkdir -p -- "$(dirname -- "$rc_file")"
touch -- "$rc_file"

echo "📦 Installing Go tools into $go_bin..."
GOBIN="$go_bin" make -C "$go_dir" install

for tool in commits rename; do
    [ -x "$go_bin/$tool" ] || die "Expected $go_bin/$tool after make install."
done

begin_marker="# >>> atesoglu tools (managed by tools/scripts/register.sh) >>>"
end_marker="# <<< atesoglu tools <<<"

# Drop the previously managed block so repeated runs and repo moves stay clean.
if grep -qF -- "$begin_marker" "$rc_file"; then
    tmp_file="$(mktemp "${rc_file}.XXXXXX")"
    awk -v begin="$begin_marker" -v end="$end_marker" '
        $0 == begin { inside = 1; next }
        $0 == end { inside = 0; next }
        !inside
    ' "$rc_file" >"$tmp_file"
    cat -- "$tmp_file" >"$rc_file"
    rm -f -- "$tmp_file"
fi

# Make sure the managed block starts on its own line.
if [ -s "$rc_file" ] && [ -n "$(tail -c 1 -- "$rc_file")" ]; then
    printf '\n' >>"$rc_file"
fi

{
    printf '%s\n' "$begin_marker"
    for script_dir in "$scripts_root/stack" "$scripts_root/repos" "$scripts_root/files"; do
        # "$PATH" is escaped so it is written literally and expands when sourced.
        printf 'export PATH=%q:"%s"\n' "$script_dir" "\$PATH"
    done
    printf 'export PATH=%q:"%s"\n' "$go_bin" "\$PATH"
    printf '%s\n' "$end_marker"
} >>"$rc_file"

echo "✅ Registered $scripts_root/{stack,repos,files} and $go_bin in $rc_file"
echo "✅ Installed $go_bin/commits and $go_bin/rename"
echo "👉 Run 'source $rc_file' or open a new terminal to pick up the PATH changes."
