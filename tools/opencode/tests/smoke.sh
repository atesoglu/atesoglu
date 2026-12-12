#!/usr/bin/env bash
# Isolated smoke tests for the OpenCode harness.
#
# Every run uses temporary HOME/XDG directories. This script never writes to the
# real OpenCode config, state, sessions, or database.

set -Eeuo pipefail
IFS=$'\n\t'

SCRIPT_DIR="$(cd -- "$(dirname -- "$(readlink -f -- "${BASH_SOURCE[0]}")")" && pwd)"
OPENCODE_DIR="$(cd -- "$SCRIPT_DIR/.." && pwd)"
REPO_ROOT="$(cd -- "$OPENCODE_DIR/../.." && pwd)"
CONFIGURE="$OPENCODE_DIR/configure.sh"
PAYLOAD="$OPENCODE_DIR/payload"
PERMISSIONS_CHECK="$OPENCODE_DIR/lib/assert-permissions.jq"
CATALOG_FIXTURE="$OPENCODE_DIR/tests/fixtures/catalog.txt"

PASS=0
FAIL=0
TMP_ROOT="$(mktemp -d "${TMPDIR:-/tmp}/atesoglu-opencode-smoke.XXXXXX")"

cleanup() {
    rm -rf -- "$TMP_ROOT"
}
trap cleanup EXIT

pass() {
    PASS=$((PASS + 1))
    printf 'ok   %s\n' "$1"
}

fail() {
    FAIL=$((FAIL + 1))
    printf 'FAIL %s\n' "$1" >&2
}

assert_file() {
    local path="$1"
    local label="$2"
    if [[ -f "$path" ]]; then
        pass "$label"
    else
        fail "$label (missing file: $path)"
    fi
}

assert_absent() {
    local path="$1"
    local label="$2"
    if [[ ! -e "$path" && ! -L "$path" ]]; then
        pass "$label"
    else
        fail "$label (still exists: $path)"
    fi
}

assert_symlink_to() {
    local path="$1"
    local target="$2"
    local label="$3"
    if [[ -L "$path" && "$(readlink -- "$path")" == "$target" ]]; then
        pass "$label"
    else
        fail "$label (expected symlink to $target)"
    fi
}

run_env() {
    local home="$1"
    shift
    env -u OPENCODE_CONFIG -u OPENCODE_CONFIG_CONTENT \
        HOME="$home" \
        XDG_CONFIG_HOME="$home/.config" \
        XDG_DATA_HOME="$home/.local/share" \
        XDG_CACHE_HOME="$home/.cache" \
        XDG_STATE_HOME="$home/.local/state" \
        OPENCODE_CONFIG_DIR="$home/.config/opencode" \
        OPENCODE_DISABLE_PROJECT_CONFIG=1 \
        ATESOGLU_OPENCODE_CATALOG="$CATALOG_FIXTURE" \
        "$@"
}

run_configure() {
    local home="$1"
    shift
    run_env "$home" "$CONFIGURE" "$@"
}

static_checks() {
    local script
    for script in "$CONFIGURE" "$OPENCODE_DIR"/lib/*.sh "$OPENCODE_DIR"/tests/*.sh; do
        if bash -n "$script"; then
            pass "bash -n $(basename -- "$script")"
        else
            fail "bash -n $script"
        fi
    done

    if command -v shellcheck >/dev/null 2>&1; then
        if shellcheck -x "$CONFIGURE" "$OPENCODE_DIR"/lib/*.sh "$OPENCODE_DIR"/tests/*.sh; then
            pass "shellcheck"
        else
            fail "shellcheck"
        fi
    else
        printf 'skip shellcheck (not installed)\n'
    fi

    if command -v shfmt >/dev/null 2>&1; then
        if shfmt -d "$CONFIGURE" "$OPENCODE_DIR"/lib/*.sh "$OPENCODE_DIR"/tests/*.sh; then
            pass "shfmt -d"
        else
            fail "shfmt -d"
        fi
    else
        printf 'skip shfmt (not installed)\n'
    fi
}

test_help() {
    if "$CONFIGURE" --help | grep -q 'Usage:'; then
        pass "--help"
    else
        fail "--help"
    fi
}

test_copy_cycle() {
    local home="$TMP_ROOT/copy-home"
    local config="$home/.config/opencode"
    local state="$home/.local/state/atesoglu-opencode"
    local agents_json="$TMP_ROOT/copy-agents.json"

    mkdir -p "$home"

    if run_configure "$home" --yes; then
        pass "isolated apply"
    else
        fail "isolated apply"
        return
    fi

    assert_file "$config/opencode.jsonc" "opencode.jsonc installed"
    assert_file "$config/AGENTS.md" "AGENTS.md installed"
    assert_file "$config/agents/orchestrator.md" "orchestrator agent installed"
    assert_file "$config/agents/architect.md" "architect agent installed"
    assert_file "$config/agents/implementer.md" "implementer agent installed"
    assert_file "$config/agents/tester.md" "tester agent installed"
    assert_file "$config/agents/reviewer.md" "reviewer agent installed"
    assert_file "$config/commands/deliver.md" "deliver command installed"
    assert_file "$config/skills/repo-investigation/SKILL.md" "repo-investigation skill installed"
    assert_file "$config/skills/pr-review/SKILL.md" "pr-review skill installed"
    assert_file "$config/skills/test-strategy/SKILL.md" "test-strategy skill installed"
    assert_file "$config/skills/medium-article/SKILL.md" "medium-article skill installed"
    assert_file "$state/manifest.tsv" "manifest installed"

    if run_configure "$home" --check; then
        pass "--check after apply"
    else
        fail "--check after apply"
    fi

    if run_configure "$home" --yes >"$TMP_ROOT/second-apply.out" 2>&1; then
        if grep -q 'already in sync' "$TMP_ROOT/second-apply.out"; then
            pass "second apply is a no-op"
        else
            fail "second apply was not a no-op"
        fi
    else
        fail "second apply"
    fi

    if run_env "$home" opencode debug agents --standalone >"$agents_json" 2>"$TMP_ROOT/agents.err"; then
        if [[ "$(jq -c -f "$PERMISSIONS_CHECK" "$agents_json")" == "[]" ]]; then
            pass "effective permission assertions"
        else
            fail "effective permission assertions"
        fi
    else
        cat "$TMP_ROOT/agents.err" >&2
        fail "opencode debug agents"
    fi

    printf '\n<!-- smoke test edit -->\n' >>"$config/AGENTS.md"
    if run_configure "$home" --check >"$TMP_ROOT/drift.out" 2>&1; then
        fail "--check detects drift"
    else
        pass "--check detects drift"
    fi

    cp -- "$PAYLOAD/AGENTS.md" "$config/AGENTS.md"
    printf 'keep me\n' >"$config/foreign.txt"

    if run_configure "$home" --uninstall --yes >"$TMP_ROOT/uninstall.out" 2>&1; then
        pass "uninstall"
    else
        fail "uninstall"
    fi

    assert_absent "$config/opencode.jsonc" "uninstall removes opencode.jsonc"
    assert_absent "$config/agents/architect.md" "uninstall removes a managed agent"
    assert_file "$config/foreign.txt" "uninstall preserves foreign files"
    assert_absent "$state/manifest.tsv" "uninstall removes an empty manifest"
}

test_link_cycle() {
    local home="$TMP_ROOT/link-home"
    local config="$home/.config/opencode"

    mkdir -p "$home"

    if run_configure "$home" --yes --link; then
        pass "link apply"
    else
        fail "link apply"
        return
    fi

    assert_symlink_to "$config/agents/architect.md" "$PAYLOAD/agents/architect.md" "agent is a symlink"
    if [[ -f "$config/opencode.jsonc" && ! -L "$config/opencode.jsonc" ]]; then
        pass "rendered config is a regular file in link mode"
    else
        fail "rendered config is a regular file in link mode"
    fi

    if run_configure "$home" --check --link; then
        pass "--check --link"
    else
        fail "--check --link"
    fi
    if run_configure "$home" --check; then
        pass "--check follows the manifest link mode"
    else
        fail "--check follows the manifest link mode"
    fi

    if run_configure "$home" --uninstall --yes; then
        pass "link uninstall"
    else
        fail "link uninstall"
    fi
    assert_absent "$config/agents/architect.md" "uninstall removes a managed symlink"
}

test_foreign_conflict() {
    local home="$TMP_ROOT/conflict-home"
    local config="$home/.config/opencode"
    local state="$home/.local/state/atesoglu-opencode"

    mkdir -p "$config"
    printf '{}\n' >"$config/opencode.json"

    if run_configure "$home" --yes >"$TMP_ROOT/conflict.out" 2>&1; then
        fail "unmanaged opencode.json blocks apply"
    else
        pass "unmanaged opencode.json blocks apply"
    fi
    assert_file "$config/opencode.json" "conflict leaves opencode.json in place"

    if run_configure "$home" --yes --force >"$TMP_ROOT/conflict-force.out" 2>&1; then
        pass "--force resolves the config slot conflict"
    else
        fail "--force resolves the config slot conflict"
    fi
    assert_absent "$config/opencode.json" "force removes opencode.json"
    assert_file "$config/opencode.jsonc" "force installs opencode.jsonc"
    if find "$state/backups" -type f -name 'opencode.json' -print -quit 2>/dev/null | grep -q .; then
        pass "force backs up opencode.json"
    else
        fail "force backs up opencode.json"
    fi

    run_configure "$home" --uninstall --yes >/dev/null 2>&1 || true
}

test_dry_run() {
    local home="$TMP_ROOT/dry-home"
    local config="$home/.config/opencode"

    mkdir -p "$home"

    if run_configure "$home" --dry-run --yes >"$TMP_ROOT/dry.out" 2>&1; then
        pass "dry run"
    else
        fail "dry run"
    fi
    if [[ ! -e "$config/opencode.jsonc" ]]; then
        pass "dry run writes no config"
    else
        fail "dry run writes no config"
    fi
}

main() {
    static_checks
    test_help
    test_copy_cycle
    test_link_cycle
    test_foreign_conflict
    test_dry_run

    printf '\n%d passed, %d failed\n' "$PASS" "$FAIL"
    ((FAIL == 0))
}

main "$@"
