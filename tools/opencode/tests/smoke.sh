#!/usr/bin/env bash
# Isolated smoke tests for the OpenCode harness.
#
# Every run uses temporary HOME/XDG directories. This script never writes to the
# real OpenCode config, state, sessions, or database.

set -Eeuo pipefail
IFS=$'\n\t'

SCRIPT_DIR="$(cd -- "$(dirname -- "$(readlink -f -- "${BASH_SOURCE[0]}")")" && pwd)"
OPENCODE_DIR="$(cd -- "$SCRIPT_DIR/.." && pwd)"
CONFIGURE="$OPENCODE_DIR/configure.sh"
PAYLOAD="$OPENCODE_DIR/payload"
PERMISSIONS_CHECK="$OPENCODE_DIR/lib/assert-permissions.jq"
POLICIES_CHECK="$OPENCODE_DIR/lib/assert-policies.jq"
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

assert_profile() {
    local path="$1"
    local expected="$2"
    local label="$3"
    if [[ -f "$path" && "$(<"$path")" == "$expected" ]]; then
        pass "$label"
    else
        fail "$label (expected profile $expected)"
    fi
}

assert_contains() {
    local path="$1"
    local needle="$2"
    local label="$3"
    if grep -Fq -- "$needle" "$path"; then
        pass "$label"
    else
        fail "$label (missing: $needle)"
    fi
}

assert_not_contains() {
    local path="$1"
    local needle="$2"
    local label="$3"
    if grep -Fq -- "$needle" "$path"; then
        fail "$label (unexpected: $needle)"
    else
        pass "$label"
    fi
}

run_env() {
    local home="$1"
    shift
    env -u OPENCODE_CONFIG -u OPENCODE_CONFIG_CONTENT \
        -u OPENCODE_PROFILE -u ATESOGLU_OPENCODE_MODELS \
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

run_configure_with_models() {
    local home="$1"
    local models="$2"
    shift 2
    env -u OPENCODE_CONFIG -u OPENCODE_CONFIG_CONTENT -u OPENCODE_PROFILE \
        HOME="$home" \
        XDG_CONFIG_HOME="$home/.config" \
        XDG_DATA_HOME="$home/.local/share" \
        XDG_CACHE_HOME="$home/.cache" \
        XDG_STATE_HOME="$home/.local/state" \
        OPENCODE_CONFIG_DIR="$home/.config/opencode" \
        OPENCODE_DISABLE_PROJECT_CONFIG=1 \
        ATESOGLU_OPENCODE_CATALOG="$CATALOG_FIXTURE" \
        ATESOGLU_OPENCODE_MODELS="$models" \
        "$CONFIGURE" "$@"
}

run_configure_profile_env() {
    local home="$1"
    local profile="$2"
    shift 2
    env -u OPENCODE_CONFIG -u OPENCODE_CONFIG_CONTENT -u ATESOGLU_OPENCODE_MODELS \
        OPENCODE_PROFILE="$profile" \
        HOME="$home" \
        XDG_CONFIG_HOME="$home/.config" \
        XDG_DATA_HOME="$home/.local/share" \
        XDG_CACHE_HOME="$home/.cache" \
        XDG_STATE_HOME="$home/.local/state" \
        OPENCODE_CONFIG_DIR="$home/.config/opencode" \
        OPENCODE_DISABLE_PROJECT_CONFIG=1 \
        ATESOGLU_OPENCODE_CATALOG="$CATALOG_FIXTURE" \
        "$CONFIGURE" "$@"
}

# Runs configure.sh under a pseudo-terminal so the interactive confirmation
# branch can be tested. Requires python3; callers skip when it is unavailable.
run_configure_tty() {
    local home="$1"
    local answer="$2"
    shift 2
    python3 - "$home" "$CATALOG_FIXTURE" "$answer" "$CONFIGURE" "$@" <<'PY'
import os
import pty
import sys

home, catalog, answer, configure, *args = sys.argv[1:]
pid, fd = pty.fork()
if pid == 0:
    env = os.environ.copy()
    for key in (
        "OPENCODE_CONFIG",
        "OPENCODE_CONFIG_CONTENT",
        "OPENCODE_PROFILE",
        "ATESOGLU_OPENCODE_MODELS",
    ):
        env.pop(key, None)
    env.update(
        {
            "HOME": home,
            "XDG_CONFIG_HOME": home + "/.config",
            "XDG_DATA_HOME": home + "/.local/share",
            "XDG_CACHE_HOME": home + "/.cache",
            "XDG_STATE_HOME": home + "/.local/state",
            "OPENCODE_CONFIG_DIR": home + "/.config/opencode",
            "OPENCODE_DISABLE_PROJECT_CONFIG": "1",
            "ATESOGLU_OPENCODE_CATALOG": catalog,
        }
    )
    os.execvpe(configure, [configure, *args], env)

os.write(fd, answer.encode())
output = bytearray()
while True:
    try:
        chunk = os.read(fd, 4096)
    except OSError:
        break
    if not chunk:
        break
    output += chunk
_, status = os.waitpid(pid, 0)
sys.stdout.write(output.decode(errors="replace"))
sys.exit(os.waitstatus_to_exitcode(status))
PY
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
    if grep -q 'Usage:' < <("$CONFIGURE" --help); then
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
    assert_contains "$config/opencode.jsonc" '"directory": "~/.local/share/opencode/worktrees"' "worktree directory is configured"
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
    assert_file "$state/profile" "profile state installed"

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
    assert_absent "$state/profile" "uninstall removes profile state"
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
    if grep -q . < <(find "$state/backups" -type f -name 'opencode.json' -print -quit 2>/dev/null); then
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
    if grep -q 'would record profile free-tier' "$TMP_ROOT/dry.out"; then
        pass "dry run previews the profile state change"
    else
        fail "dry run previews the profile state change"
    fi
}

test_profile_switch() {
    local home="$TMP_ROOT/profile-home"
    local config="$home/.config/opencode"
    local state="$home/.local/state/atesoglu-opencode"
    local profile_file="$state/profile"
    local config_file="$config/opencode.jsonc"
    local drift_out="$TMP_ROOT/profile-drift.out"

    mkdir -p "$home"

    if run_configure "$home" --yes; then
        pass "profile switch: free-tier apply"
    else
        fail "profile switch: free-tier apply"
        return
    fi
    assert_profile "$profile_file" "free-tier" "profile state records free-tier"
    assert_contains "$config_file" '"resource": "opencode", "effect": "allow"' "free-tier allows opencode"

    if run_configure "$home" --check --profile claude >"$drift_out" 2>&1; then
        fail "profile check detects a different requested profile"
    else
        pass "profile check detects a different requested profile"
    fi
    if grep -q 'drift profile:' "$drift_out"; then
        pass "profile drift names the profile file"
    else
        fail "profile drift names the profile file"
    fi

    if run_configure "$home" --yes --profile claude; then
        pass "profile switch: claude apply"
    else
        fail "profile switch: claude apply"
        return
    fi
    assert_profile "$profile_file" "claude" "profile state records claude"
    assert_contains "$config_file" '"resource": "anthropic", "effect": "allow"' "claude allows anthropic"
    assert_not_contains "$config_file" '"resource": "opencode", "effect": "allow"' "claude does not allow opencode"

    if run_configure "$home" --check; then
        pass "check uses the recorded claude profile"
    else
        fail "check uses the recorded claude profile"
    fi
    if run_configure "$home" --check --profile claude; then
        pass "check accepts the explicit claude profile"
    else
        fail "check accepts the explicit claude profile"
    fi

    if run_configure "$home" --yes --profile free-tier; then
        pass "profile switch: back to free-tier"
    else
        fail "profile switch: back to free-tier"
    fi
    assert_profile "$profile_file" "free-tier" "profile state returns to free-tier"
    assert_contains "$config_file" '"resource": "opencode", "effect": "allow"' "free-tier allows opencode again"

    if run_configure "$home" --uninstall --yes; then
        pass "profile switch: uninstall"
    else
        fail "profile switch: uninstall"
    fi
    assert_absent "$profile_file" "uninstall removes profile state"
}

test_profile_state_cleanup() {
    local home="$TMP_ROOT/profile-cleanup-home"
    local state="$home/.local/state/atesoglu-opencode"
    local out="$TMP_ROOT/profile-cleanup.out"

    mkdir -p "$home"

    if run_configure "$home" --yes >"$out" 2>&1; then
        pass "profile cleanup: apply"
    else
        fail "profile cleanup: apply"
        return
    fi

    rm -f -- "$state/manifest.tsv"
    if run_configure "$home" --uninstall --yes >"$out" 2>&1; then
        pass "profile cleanup: uninstall without manifest"
    else
        fail "profile cleanup: uninstall without manifest"
    fi
    assert_absent "$state/profile" "profile cleanup: profile state removed"
}

test_policy_assertions() {
    local config="$TMP_ROOT/policy-assert.json"
    local out

    cat >"$config" <<'JSON'
[
  {
    "type": "document",
    "info": {
      "policies": [
        { "action": "provider.use", "resource": "*", "effect": "allow" }
      ]
    }
  }
]
JSON
    out="$(jq -c --arg allowed "opencode" -f "$POLICIES_CHECK" "$config")"
    if [[ "$out" == "[]" ]]; then
        fail "policy assertions reject a wildcard provider allow"
    else
        pass "policy assertions reject a wildcard provider allow"
    fi
    if grep -Fq 'first policy must deny every provider' <<<"$out"; then
        pass "policy assertions name the missing deny-all rule"
    else
        fail "policy assertions name the missing deny-all rule"
    fi

    cat >"$config" <<'JSON'
[
  {
    "type": "document",
    "info": {
      "policies": [
        { "action": "provider.use", "resource": "*", "effect": "deny" },
        { "action": "provider.use", "resource": "anthropic", "effect": "allow" }
      ]
    }
  }
]
JSON
    out="$(jq -c --arg allowed "opencode" -f "$POLICIES_CHECK" "$config")"
    if grep -Fq 'do not match ALLOWED_PROVIDERS' <<<"$out"; then
        pass "policy assertions reject a provider outside the profile"
    else
        fail "policy assertions reject a provider outside the profile"
    fi
}

test_profile_precedence() {
    local home="$TMP_ROOT/precedence-home"
    local state="$home/.local/state/atesoglu-opencode"
    local out="$TMP_ROOT/precedence.out"

    mkdir -p "$home"

    if run_configure "$home" --yes >"$out" 2>&1; then
        pass "precedence: free-tier apply"
    else
        fail "precedence: free-tier apply"
        return
    fi

    if run_configure_profile_env "$home" claude --check >"$out" 2>&1; then
        fail "OPENCODE_PROFILE overrides the recorded profile"
    elif grep -q 'recorded free-tier; expected claude' "$out"; then
        pass "OPENCODE_PROFILE overrides the recorded profile"
    else
        fail "OPENCODE_PROFILE override message"
    fi

    if run_configure_profile_env "$home" claude --check --profile free-tier; then
        pass "--profile overrides OPENCODE_PROFILE"
    else
        fail "--profile overrides OPENCODE_PROFILE"
    fi

    if run_configure_profile_env "$home" claude --yes >"$out" 2>&1; then
        pass "OPENCODE_PROFILE applies the selected profile"
    else
        fail "OPENCODE_PROFILE applies the selected profile"
    fi
    assert_profile "$state/profile" "claude" "OPENCODE_PROFILE records claude"

    if run_configure "$home" --check; then
        pass "recorded profile is the fallback"
    else
        fail "recorded profile is the fallback"
    fi

    if run_configure "$home" --yes --profile free-tier >"$out" 2>&1; then
        pass "precedence: switch back to free-tier"
    else
        fail "precedence: switch back to free-tier"
    fi
    rm -f -- "$state/profile"

    if run_configure "$home" --check; then
        pass "an install with no recorded profile defaults to free-tier"
    else
        fail "an install with no recorded profile defaults to free-tier"
    fi
    if run_configure "$home" --yes >"$out" 2>&1; then
        pass "applying without a recorded profile succeeds"
    else
        fail "applying without a recorded profile succeeds"
    fi
    assert_profile "$state/profile" "free-tier" "apply recreates the free-tier profile state"

    run_configure "$home" --uninstall --yes >/dev/null 2>&1 || true
}

test_corrupt_profile_state() {
    local home="$TMP_ROOT/corrupt-profile-home"
    local state="$home/.local/state/atesoglu-opencode"
    local out="$TMP_ROOT/corrupt-profile.out"

    mkdir -p "$home"

    if run_configure "$home" --yes >"$out" 2>&1; then
        pass "corrupt profile: apply"
    else
        fail "corrupt profile: apply"
        return
    fi

    printf 'Not A Profile!\n' >"$state/profile"
    if run_configure "$home" --check >"$out" 2>&1; then
        fail "check reports an invalid recorded profile"
    elif grep -q 'recorded profile is empty or invalid' "$out"; then
        pass "check reports an invalid recorded profile"
    else
        fail "check reports an invalid recorded profile"
    fi

    if run_configure "$home" --yes --profile free-tier >"$out" 2>&1; then
        pass "an explicit profile repairs invalid state"
    else
        fail "an explicit profile repairs invalid state"
    fi
    if grep -q 'Ignoring an empty or invalid recorded profile' "$out"; then
        pass "state repair warns about the invalid record"
    else
        fail "state repair warns about the invalid record"
    fi
    assert_profile "$state/profile" "free-tier" "state repair records the requested profile"

    : >"$state/profile"
    if run_configure "$home" --yes >"$out" 2>&1; then
        pass "an empty recorded profile falls back to the default"
    else
        fail "an empty recorded profile falls back to the default"
    fi
    assert_profile "$state/profile" "free-tier" "empty state is repaired to free-tier"

    run_configure "$home" --uninstall --yes >/dev/null 2>&1 || true
}

test_model_policy() {
    local home="$TMP_ROOT/policy-home"
    local models="$TMP_ROOT/policy-models.env"
    local out="$TMP_ROOT/policy.out"
    local profile needle

    mkdir -p "$home"

    cat >"$models" <<'MODELS'
DEFAULT_PROFILE="free-tier"
PROFILE="${OPENCODE_PROFILE:-$DEFAULT_PROFILE}"
FREE_PROVIDERS="opencode"
MANUAL_ONLY_PROVIDERS="ollama"
unset BUILD ORCHESTRATOR ARCHITECT IMPLEMENTER TESTER REVIEWER FAST VISION
case "$PROFILE" in
    free-tier)
        ALLOWED_PROVIDERS="opencode ollama"
        ALLOW_PAID="no"
        BUILD="opencode/deepseek-v4.1-flash-free"
        ORCHESTRATOR="opencode/deepseek-v4.1-flash-free"
        ARCHITECT="opencode/deepseek-v4.1-flash-free"
        IMPLEMENTER="opencode/deepseek-v4.1-flash-free"
        TESTER="opencode/deepseek-v4.1-flash-free"
        REVIEWER="opencode/deepseek-v4.1-flash-free"
        FAST="opencode/deepseek-v4.1-flash-free"
        VISION=""
        ;;
    bad-manual)
        ALLOWED_PROVIDERS="opencode ollama"
        ALLOW_PAID="no"
        BUILD="ollama/llama3"
        ORCHESTRATOR="opencode/deepseek-v4.1-flash-free"
        ARCHITECT="opencode/deepseek-v4.1-flash-free"
        IMPLEMENTER="opencode/deepseek-v4.1-flash-free"
        TESTER="opencode/deepseek-v4.1-flash-free"
        REVIEWER="opencode/deepseek-v4.1-flash-free"
        FAST="opencode/deepseek-v4.1-flash-free"
        VISION=""
        ;;
    bad-paid)
        ALLOWED_PROVIDERS="opencode anthropic"
        ALLOW_PAID="no"
        BUILD="anthropic/claude-sonnet-5-5"
        ORCHESTRATOR="opencode/deepseek-v4.1-flash-free"
        ARCHITECT="opencode/deepseek-v4.1-flash-free"
        IMPLEMENTER="opencode/deepseek-v4.1-flash-free"
        TESTER="opencode/deepseek-v4.1-flash-free"
        REVIEWER="opencode/deepseek-v4.1-flash-free"
        FAST="opencode/deepseek-v4.1-flash-free"
        VISION=""
        ;;
    bad-provider)
        ALLOWED_PROVIDERS="opencode"
        ALLOW_PAID="no"
        BUILD="openai/gpt-5"
        ORCHESTRATOR="opencode/deepseek-v4.1-flash-free"
        ARCHITECT="opencode/deepseek-v4.1-flash-free"
        IMPLEMENTER="opencode/deepseek-v4.1-flash-free"
        TESTER="opencode/deepseek-v4.1-flash-free"
        REVIEWER="opencode/deepseek-v4.1-flash-free"
        FAST="opencode/deepseek-v4.1-flash-free"
        VISION=""
        ;;
    *)
        fail "Unknown profile: $PROFILE"
        ;;
esac
MODELS

    for profile in bad-manual bad-paid bad-provider; do
        case "$profile" in
        bad-manual) needle="manual-only" ;;
        bad-paid) needle="free-only" ;;
        bad-provider) needle="does not allow provider" ;;
        esac
        if run_configure_with_models "$home" "$models" --profile "$profile" --dry-run --yes >"$out" 2>&1; then
            fail "policy rejects $profile"
        elif grep -q -- "$needle" "$out"; then
            pass "policy rejects $profile"
        else
            fail "policy rejection message for $profile"
        fi
    done
    assert_absent "$home/.local/state/atesoglu-opencode/profile" "policy failures write no profile state"

    if run_configure "$home" --profile not-a-profile --dry-run --yes >"$out" 2>&1; then
        fail "unknown profile is rejected"
    elif grep -q 'Unknown profile' "$out"; then
        pass "unknown profile is rejected"
    else
        fail "unknown profile rejection message"
    fi
}

test_paid_confirmation() {
    local home="$TMP_ROOT/paid-home"
    local config="$home/.config/opencode"
    local state="$home/.local/state/atesoglu-opencode"
    local out="$TMP_ROOT/paid.out"

    mkdir -p "$home"

    if run_configure "$home" --yes; then
        pass "paid confirmation: free-tier apply"
    else
        fail "paid confirmation: free-tier apply"
        return
    fi

    if printf 'n\n' | run_configure "$home" --profile claude >"$out" 2>&1; then
        fail "non-interactive paid switch is refused"
    else
        pass "non-interactive paid switch is refused"
    fi
    if grep -qi 'paid' "$out"; then
        pass "paid refusal mentions paid providers"
    else
        fail "paid refusal mentions paid providers"
    fi
    assert_profile "$state/profile" "free-tier" "refused paid switch keeps free-tier state"
    assert_not_contains "$config/opencode.jsonc" '"resource": "anthropic", "effect": "allow"' "refused paid switch keeps the free-tier policy"

    if command -v python3 >/dev/null 2>&1; then
        if run_configure_tty "$home" $'n\n' --profile claude >"$out" 2>&1; then
            fail "interactive paid switch can be declined"
        elif grep -q 'Aborted; no files changed' "$out"; then
            pass "interactive paid switch can be declined"
        else
            fail "interactive paid switch can be declined"
        fi
        assert_profile "$state/profile" "free-tier" "declined paid switch keeps free-tier state"

        if run_configure_tty "$home" $'y\ny\n' --profile claude >"$out" 2>&1; then
            pass "interactive paid switch can be accepted"
        else
            fail "interactive paid switch can be accepted"
        fi
        assert_profile "$state/profile" "claude" "accepted paid switch records claude"
        assert_contains "$config/opencode.jsonc" '"resource": "anthropic", "effect": "allow"' "accepted paid switch installs the claude policy"

        run_configure "$home" --yes --profile free-tier >/dev/null 2>&1 || true
    else
        printf 'skip interactive paid confirmation (python3 not installed)\n'
    fi

    run_configure "$home" --uninstall --yes >/dev/null 2>&1 || true
}

main() {
    static_checks
    test_help
    test_copy_cycle
    test_link_cycle
    test_foreign_conflict
    test_dry_run
    test_profile_switch
    test_profile_state_cleanup
    test_profile_precedence
    test_corrupt_profile_state
    test_policy_assertions
    test_model_policy
    test_paid_confirmation

    printf '\n%d passed, %d failed\n' "$PASS" "$FAIL"
    ((FAIL == 0))
}

main "$@"
