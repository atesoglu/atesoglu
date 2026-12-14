#!/usr/bin/env bash
# shellcheck source-path=SCRIPTDIR
# Isolated tests for tools/provision/provision.sh.
#
# Every case uses a temporary HOME, PATH, OS release, requirements file, and
# command mocks. Nothing here installs packages, edits the real PATH, or calls
# the real configure.sh.

set -Eeuo pipefail

SCRIPT_DIR="$(cd -- "$(dirname -- "$(readlink -f -- "${BASH_SOURCE[0]}")")" && pwd -P)"
PROVISION_DIR="$(cd -- "$SCRIPT_DIR/.." && pwd -P)"
PROVISION="$PROVISION_DIR/provision.sh"

PASS=0
FAIL=0
FAILED_NAMES=()

TMP_ROOT="$(mktemp -d "${TMPDIR:-/tmp}/atesoglu-provision-test.XXXXXX")"
trap 'rm -rf -- "$TMP_ROOT"' EXIT

BIN="$TMP_ROOT/bin"
mkdir -p "$BIN"

# PATH="$BIN" is used for the missing-command test, so the absolute basics must
# be reachable without /usr/bin.
ln -s "$(command -v bash)" "$BIN/bash"
ln -s "$(command -v dirname)" "$BIN/dirname"
ln -s "$(command -v readlink)" "$BIN/readlink"

MIN_BIN="$TMP_ROOT/minbin"
mkdir -p "$MIN_BIN"
ln -s "$(command -v bash)" "$MIN_BIN/bash"
ln -s "$(command -v dirname)" "$MIN_BIN/dirname"
ln -s "$(command -v readlink)" "$MIN_BIN/readlink"

# Mocks -----------------------------------------------------------------------

write_mock() {
    local name="$1"
    cat >"$BIN/$name"
    chmod +x "$BIN/$name"
}

for name in shellcheck shfmt clang clang-format clang-tidy dotnet node cargo rustfmt podman python3 gofmt; do
    write_mock "$name" <<'EOF'
#!/usr/bin/env bash
printf '%s 1.0.0\n' "$(basename "$0")"
EOF
done

write_mock git <<'EOF'
#!/usr/bin/env bash
if [[ "${1:-}" == "--version" ]]; then
    printf 'git version 2.43.0\n'
    exit 0
fi
exit 0
EOF

write_mock opencode <<'EOF'
#!/usr/bin/env bash
printf 'opencode %s\n' "$*" >>"$MOCK_LOG"
case "${1:-}" in
    --version) printf 'opencode v2.5.1\n' ;;
    auth)
        case "${2:-}" in
            list) exit "${MOCK_OPENCODE_AUTH_STATUS:-0}" ;;
            login) exit 0 ;;
        esac
        ;;
esac
EOF

write_mock gh <<'EOF'
#!/usr/bin/env bash
printf 'gh %s\n' "$*" >>"$MOCK_LOG"
case "${1:-} ${2:-}" in
    "auth status") exit "${MOCK_GH_AUTH_STATUS:-0}" ;;
    "auth login") exit 0 ;;
esac
if [[ "${1:-}" == "--version" ]]; then
    printf 'gh version 2.0.0\n'
fi
EOF

write_mock az <<'EOF'
#!/usr/bin/env bash
printf 'az %s\n' "$*" >>"$MOCK_LOG"
case "${1:-} ${2:-}" in
    "account show") exit "${MOCK_AZ_AUTH_STATUS:-0}" ;;
esac
if [[ "${1:-}" == "version" ]]; then
    if [[ " $* " == *" --query "* ]]; then
        printf '2.0.0\n'
    else
        printf '{"azure-cli":"2.0.0"}\n'
    fi
fi
EOF

write_mock code <<'EOF'
#!/usr/bin/env bash
if [[ "${1:-}" == "--version" ]]; then
    printf '1.99.0\n'
fi
exit 0
EOF

write_mock go <<'EOF'
#!/usr/bin/env bash
case "${1:-}" in
    env)
        case "${2:-}" in
            GOBIN) printf '%s\n' "$HOME/go/bin" ;;
            GOPATH) printf '%s\n' "$HOME/go" ;;
        esac
        ;;
    version) printf 'go version go1.27.5 linux/amd64\n' ;;
    *) printf 'go version go1.27.5 linux/amd64\n' ;;
esac
EOF

write_mock make <<'EOF'
#!/usr/bin/env bash
# shellcheck disable=SC2086  # intentional word splitting of the mock tool list
printf 'make %s\n' "$*" >>"$MOCK_LOG"
if [[ "$*" == *"list"* ]]; then
    printf '%s\n' "${MOCK_GO_TOOLS:-fakecli}"
    exit 0
fi
if [[ "$*" == *"install"* ]]; then
    if [[ "${MOCK_MAKE_INSTALL_FAIL:-0}" == "1" ]]; then
        exit 1
    fi
    mkdir -p -- "$GOBIN"
    for tool in ${MOCK_GO_TOOLS:-fakecli}; do
        printf '#!/bin/sh\nexit 0\n' >"$GOBIN/$tool"
        chmod +x "$GOBIN/$tool"
    done
fi
exit 0
EOF

write_mock sudo <<'EOF'
#!/usr/bin/env bash
printf 'sudo %s\n' "$*" >>"$MOCK_LOG"
if [[ "${1:-}" == "-v" ]]; then
    exit "${MOCK_SUDO_V_FAIL:-0}"
fi
shift
case "${1:-}" in
    dnf)
        shift
        exec dnf "$@"
        ;;
    rpm | install) exit 0 ;;
    *) exit 0 ;;
esac
EOF

write_mock dnf <<'EOF'
#!/usr/bin/env bash
printf 'dnf %s\n' "$*" >>"$MOCK_LOG"
if [[ -n "${MOCK_DNF_FAIL:-}" && "$*" == *"$MOCK_DNF_FAIL"* ]]; then
    exit 1
fi
exit 0
EOF

write_mock rustup <<'EOF'
#!/usr/bin/env bash
printf 'rustup %s\n' "$*" >>"$MOCK_LOG"
exit 0
EOF

write_mock curl <<'EOF'
#!/usr/bin/env bash
url=""
dest=""
while (($# > 0)); do
    case "$1" in
        -o)
            dest="$2"
            shift 2
            ;;
        -*)
            shift
            ;;
        *)
            url="$1"
            shift
            ;;
    esac
done
printf 'curl %s\n' "$url" >>"$MOCK_LOG"
case "$url" in
    *repodata/repomd.xml) exit "${MOCK_REPO_UNAVAILABLE:-0}" ;;
    *go.dev/dl/?mode=json*)
        sha="$(printf 'a%.0s' {1..64})"
        printf '[{"version":"go1.27.5","files":[{"filename":"go1.27.5.linux-amd64.tar.gz","sha256":"%s"},{"filename":"go1.27.5.linux-arm64.tar.gz","sha256":"%s"}]}]\n' \
            "$sha" "$sha"
        ;;
    *nodejs.org/dist/index.json*) printf '[{"version":"v22.0.0","lts":"Jod"}]\n' ;;
    *SHASUMS256.txt*) printf '%s  node-v22.0.0-linux-x64.tar.xz\n' "${MOCK_NODE_SHA:?}" >"$dest" ;;
    *node-v22.0.0-linux-x64.tar.xz*)
        cp -- "${MOCK_NODE_TARBALL:?}" "$dest"
        ;;
    *opencode.ai/install*)
        printf 'wrong-opencode-installer\n' >>"$MOCK_LOG"
        exit 1
        ;;
    *opencode.ai/v2/install*)
        cat <<'INSTALLER'
#!/usr/bin/env bash
printf 'opencode-installer %s\n' "$*" >>"$MOCK_LOG"
mkdir -p "$HOME/.opencode/bin"
printf '#!/bin/sh\nexit 0\n' >"$HOME/.opencode/bin/opencode"
chmod +x "$HOME/.opencode/bin/opencode"
INSTALLER
        ;;
    *dot.net/v1/dotnet-install.sh*)
        cat >"$dest" <<'INSTALLER'
#!/usr/bin/env bash
printf 'dotnet-install %s\n' "$*" >>"$MOCK_LOG"
INSTALLER
        ;;
    *code.visualstudio.com*)
        if [[ -n "$dest" ]]; then
            cp -- "${MOCK_CODE_TARBALL:?}" "$dest"
        fi
        ;;
    *) : ;;
esac
EOF

write_mock configure-mock <<'EOF'
#!/usr/bin/env bash
printf 'configure:%s\n' "$*" >>"$MOCK_LOG"
exit "${MOCK_CONFIGURE_FAIL:-0}"
EOF

# Helpers ---------------------------------------------------------------------

pass() {
    PASS=$((PASS + 1))
    printf 'ok %d - %s\n' "$PASS" "$1"
}

fail() {
    FAIL=$((FAIL + 1))
    FAILED_NAMES+=("$1")
    printf 'not ok %d - %s\n' "$FAIL" "$1"
    if (($# > 1)); then
        printf '# %s\n' "$2" >&2
    fi
}

assert_status() {
    local expected="$1" label="$2"
    if [[ "$STATUS" == "$expected" ]]; then
        pass "$label"
    else
        fail "$label" "expected exit $expected, got $STATUS; $(tail -n 5 "$CASE/output.txt")"
    fi
}

assert_contains() {
    local label="$1" needle="$2"
    if [[ "$OUTPUT" == *"$needle"* ]]; then
        pass "$label"
    else
        fail "$label" "output does not contain: $needle"
    fi
}

assert_not_contains() {
    local label="$1" needle="$2"
    if [[ "$OUTPUT" != *"$needle"* ]]; then
        pass "$label"
    else
        fail "$label" "output unexpectedly contains: $needle"
    fi
}

assert_file() {
    local label="$1" path="$2"
    if [[ -e "$path" ]]; then
        pass "$label"
    else
        fail "$label" "missing: $path"
    fi
}

assert_file_contains() {
    local label="$1" path="$2" needle="$3"
    if grep -qF -- "$needle" "$path" 2>/dev/null; then
        pass "$label"
    else
        fail "$label" "$path does not contain: $needle"
    fi
}

assert_file_not_contains() {
    local label="$1" path="$2" needle="$3"
    if ! grep -qF -- "$needle" "$path" 2>/dev/null; then
        pass "$label"
    else
        fail "$label" "$path unexpectedly contains: $needle"
    fi
}

assert_missing() {
    local label="$1" path="$2"
    if [[ ! -e "$path" ]]; then
        pass "$label"
    else
        fail "$label" "unexpectedly exists: $path"
    fi
}

assert_log_contains() {
    local label="$1" needle="$2"
    if grep -qF -- "$needle" "$LOG"; then
        pass "$label"
    else
        fail "$label" "log does not contain: $needle"
    fi
}

assert_log_not_contains() {
    local label="$1" needle="$2"
    if ! grep -qF -- "$needle" "$LOG"; then
        pass "$label"
    else
        fail "$label" "log unexpectedly contains: $needle"
    fi
}

assert_eq() {
    local label="$1" expected="$2" actual="$3"
    if [[ "$actual" == "$expected" ]]; then
        pass "$label"
    else
        fail "$label" "expected [$expected], got [$actual]"
    fi
}

assert_output_order() {
    local label="$1" first="$2" second="$3"
    local first_line second_line
    first_line="$(grep -nF -- "$first" "$CASE/output.txt" | head -n1 | cut -d: -f1)"
    second_line="$(grep -nF -- "$second" "$CASE/output.txt" | head -n1 | cut -d: -f1)"
    if [[ -n "$first_line" && -n "$second_line" && "$first_line" -lt "$second_line" ]]; then
        pass "$label"
    else
        fail "$label" "expected [$first] before [$second]"
    fi
}

backup_count() {
    find "$STATE/backups" -mindepth 1 -maxdepth 1 -type d 2>/dev/null | wc -l | tr -d ' '
}

new_case() {
    local name="$1"
    CASE="$TMP_ROOT/$name"
    HOME_DIR="$CASE/home"
    RC="$CASE/bashrc"
    LOG="$CASE/events.log"
    STATE="$CASE/state"
    OS_RELEASE="$CASE/os-release"
    REQUIREMENTS="$CASE/requirements.tsv"
    OUTPUT=""
    STATUS=0

    mkdir -p "$HOME_DIR" "$STATE" "$CASE/repos.d"
    : >"$LOG"
    printf 'ID=fedora\nID_LIKE="rhel fedora"\nVERSION_ID=45\n' >"$OS_RELEASE"

    unset MOCK_DNF_FAIL MOCK_MAKE_INSTALL_FAIL MOCK_CONFIGURE_FAIL MOCK_SUDO_V_FAIL \
        MOCK_GH_AUTH_STATUS MOCK_AZ_AUTH_STATUS MOCK_OPENCODE_AUTH_STATUS \
        MOCK_REPO_UNAVAILABLE MOCK_GO_TOOLS MOCK_CODE_TARBALL \
        MOCK_NODE_TARBALL MOCK_NODE_SHA
    export MOCK_LOG="$LOG"
}

invoke() {
    local run_path="$1"
    shift
    local output="$CASE/output.txt"

    set +e
    HOME="$HOME_DIR" \
        PATH="$run_path" \
        SHELL=/bin/bash \
        NO_COLOR=1 \
        MOCK_LOG="$LOG" \
        PROVISION_OS_RELEASE="$OS_RELEASE" \
        PROVISION_REQUIREMENTS_FILE="$REQUIREMENTS" \
        PROVISION_STATE_DIR="$STATE" \
        PROVISION_CONFIGURE_CMD="$BIN/configure-mock" \
        PROVISION_SUDO="$BIN/sudo" \
        PROVISION_MICROSOFT_REPO_DIR="$CASE/repos.d" \
        "$PROVISION" "$@" >"$output" 2>&1
    STATUS=$?
    set -e
    OUTPUT="$(cat -- "$output")"
}

run_provision() {
    invoke "$BIN:/usr/bin:/bin" "$@"
}

run_provision_tty() {
    local cmd
    printf -v cmd '%q ' "$PROVISION" "$@"
    set +e
    HOME="$HOME_DIR" \
        PATH="$BIN:/usr/bin:/bin" \
        SHELL=/bin/bash \
        NO_COLOR=1 \
        MOCK_LOG="$LOG" \
        PROVISION_OS_RELEASE="$OS_RELEASE" \
        PROVISION_REQUIREMENTS_FILE="$REQUIREMENTS" \
        PROVISION_STATE_DIR="$STATE" \
        PROVISION_CONFIGURE_CMD="$BIN/configure-mock" \
        PROVISION_SUDO="$BIN/sudo" \
        PROVISION_MICROSOFT_REPO_DIR="$CASE/repos.d" \
        script -qec "$cmd" /dev/null >"$CASE/output.txt" 2>&1
    STATUS=$?
    set -e
    OUTPUT="$(cat -- "$CASE/output.txt")"
}

# Tests -----------------------------------------------------------------------

test_check_passes_with_mocks() {
    new_case check-pass
    printf 'git\tyes\tany\trepository operations\tcore\tdnf\tgit\n' >"$REQUIREMENTS"

    run_provision --register-path --rc "$RC"
    assert_status 0 "register-path succeeds"
    assert_file "register-path writes the startup file" "$RC"
    : >"$LOG"

    run_provision --check --groups core --rc "$RC"
    assert_status 0 "check passes with mocked core"
    assert_contains "check reports success" "Provisioning checks passed (core)"
    assert_log_not_contains "check never runs configure" "configure:"
    assert_contains "check reports auth without prompting" "OpenCode auth is configured"
}

test_check_groups_are_independent() {
    new_case check-groups
    {
        printf 'git\tyes\tany\trepository operations\tcore\tdnf\tgit\n'
        printf 'gh\tno\tany\tGitHub workflows\tworkflow\tdnf\tgh\n'
    } >"$REQUIREMENTS"

    run_provision --register-path --rc "$RC"
    run_provision --check --groups workflow --rc "$RC"
    assert_status 0 "check accepts a non-core group alone"
    assert_contains "check scopes the dependency report" "Dependencies (workflow)"
    assert_not_contains "check does not silently add core" "opencode (group core"
}

test_shared_group_rows_are_selectable() {
    new_case shared-groups
    {
        printf 'go\tyes\tany\tGo toolchain\tcore,go\ttarball\tlatest\n'
        printf 'gofmt\tyes\tany\tGo formatting\tcore,go\tprovided\tgo\n'
        printf 'az\tno\tany\tAzure workflows\tazure,repos\tdnf\tazure-cli\n'
        printf 'python3\tno\tany\trepository encoding\trepos\tdnf\tpython3\n'
    } >"$REQUIREMENTS"

    run_provision --register-path --rc "$RC"

    run_provision --check --groups go --rc "$RC"
    assert_status 0 "shared group go is selectable"
    assert_contains "go selects the toolchain" "Dependencies (go)"
    assert_not_contains "go does not pull unrelated core rows" "git (group core"

    run_provision --check --groups repos --rc "$RC"
    assert_status 0 "repos is selectable on its own"
    assert_contains "repos selects the shared Azure CLI row" "az (group azure,repos"
    assert_contains "Azure CLI version is parsed from JSON" "az (group azure,repos, no): 2.0.0"
    assert_contains "repos selects python3" "python3 (group repos"
}

test_check_fails_for_missing_required() {
    new_case check-missing
    printf 'missingcmd\tyes\tany\tmissing tool\tcore\tdnf\tmissingcmd\n' >"$REQUIREMENTS"

    run_provision --check --groups core --rc "$RC"
    assert_status 1 "check fails when a required command is missing"
    assert_contains "missing command is named" "missingcmd"
    assert_missing "check does not create the startup file" "$RC"
    assert_log_not_contains "failed check never runs configure" "configure:"
}

test_check_fails_for_old_version() {
    new_case check-version
    printf 'git\tyes\t99.0.0\trepository operations\tcore\tdnf\tgit\n' >"$REQUIREMENTS"

    run_provision --register-path --rc "$RC"
    run_provision --check --groups core --rc "$RC"
    assert_status 1 "check fails when a minimum version is not met"
    assert_contains "version failure is reported" "older than 99.0.0"
}

test_rejects_unsupported_platform() {
    new_case platform
    printf 'ID=ubuntu\nID_LIKE=debian\n' >"$OS_RELEASE"
    printf 'git\tyes\tany\trepository operations\tcore\tdnf\tgit\n' >"$REQUIREMENTS"

    run_provision --check --groups core --rc "$RC"
    assert_status 1 "non-Fedora platform is rejected"
    assert_contains "platform failure names Fedora" "targets Fedora"
}

test_rejects_malformed_tsv() {
    new_case malformed
    printf 'git\tyes\tany\trepository operations\tcore\tdnf\n' >"$REQUIREMENTS"

    run_provision --check --groups core --rc "$RC"
    assert_status 1 "malformed TSV row is rejected"
    assert_contains "malformed TSV row explains the field count" "expected 7"

    printf 'git\tyes\tany\trepository operations\tcore\tdnf\tgit\textra\n' >"$REQUIREMENTS"
    run_provision --check --groups core --rc "$RC"
    assert_status 1 "TSV row with an extra field is rejected"
}

test_rejects_invalid_min_version() {
    new_case min-version
    printf 'git\tyes\tlatest\trepository operations\tcore\tdnf\tgit\n' >"$REQUIREMENTS"

    run_provision --check --groups core --rc "$RC"
    assert_status 1 "invalid minimum version is rejected"
    assert_contains "invalid minimum version is named" "invalid minimum version"
}

test_rejects_unsupported_source() {
    new_case source
    printf 'git\tyes\tany\trepository operations\tcore\tbogus\tgit\n' >"$REQUIREMENTS"

    run_provision --check --groups core --rc "$RC"
    assert_status 1 "unsupported source is rejected"
    assert_contains "unsupported source is named" "unsupported source"
}

test_rejects_unknown_group() {
    new_case group
    printf 'git\tyes\tany\trepository operations\tcore\tdnf\tgit\n' >"$REQUIREMENTS"

    run_provision --check --groups nope --rc "$RC"
    assert_status 2 "unknown group is a usage error"
    assert_contains "unknown group is named" "Unknown provisioning group: nope"
}

test_rejects_no_register_path() {
    new_case no-register
    printf 'git\tyes\tany\trepository operations\tcore\tdnf\tgit\n' >"$REQUIREMENTS"

    run_provision --apply --no-register-path --rc "$RC" --yes
    assert_status 2 "--no-register-path is rejected"
    assert_contains "the rejection explains PATH is mandatory" "not supported"
}

test_dry_run_changes_nothing() {
    new_case dry-run
    {
        printf 'git\tyes\tany\trepository operations\tcore\tdnf\tgit\n'
        printf 'az\tno\tany\tAzure workflows\tazure\tmicrosoft\tazure-cli\n'
        printf 'code\tno\tany\tVS Code editor\teditor\tmicrosoft\tcode\n'
    } >"$REQUIREMENTS"

    run_provision --apply --groups azure,editor --dry-run --rc "$RC" --yes
    assert_status 0 "dry-run succeeds"
    assert_contains "dry-run includes core plus selected groups" "Provisioning plan (core azure editor)"
    assert_output_order "dry-run lists core before azure" "  git " "  az "
    assert_output_order "dry-run lists azure before editor" "  az " "  code "
    assert_contains "dry-run names the configure command" "$BIN/configure-mock"
    assert_missing "dry-run does not create the startup file" "$RC"
    assert_missing "dry-run does not record versions" "$STATE/versions.tsv"
    assert_log_not_contains "dry-run does not run sudo" "sudo"
    assert_log_not_contains "dry-run does not call configure" "configure:"
}

test_markdown_group_pulls_node() {
    new_case markdown-group
    {
        printf 'git\tyes\tany\trepository operations\tcore\tdnf\tgit\n'
        printf 'node\tno\tany\tNode runtime\tnode,markdown\ttarball\tlts\n'
        printf 'npm\tno\tany\tnpm\tnode,markdown\tprovided\tnode\n'
        printf 'prettier\tno\tany\tMarkdown formatting\tmarkdown\tnpm\tprettier\n'
    } >"$REQUIREMENTS"

    run_provision --apply --groups markdown --dry-run --rc "$RC" --yes
    assert_status 0 "markdown dry-run succeeds"
    assert_contains "markdown pulls the Node runtime" "tarball:lts"
    assert_contains "markdown pulls npm" "provided:node"
    assert_contains "markdown keeps its npm CLI" "npm:prettier"
    assert_output_order "Node precedes its npm CLIs" "  node " "  prettier "
}

test_node_install_and_npm_clis() {
    new_case node-install
    local fixture="$CASE/node-fixture/node-v22.0.0-linux-x64/bin"
    mkdir -p "$fixture"
    cat >"$fixture/node" <<'EOF'
#!/usr/bin/env bash
printf 'v22.0.0\n'
EOF
    cat >"$fixture/npm" <<'EOF'
#!/usr/bin/env bash
printf 'npm %s\n' "$*" >>"$MOCK_LOG"
EOF
    chmod +x "$fixture/node" "$fixture/npm"
    tar -C "$CASE/node-fixture" -cJf "$CASE/node.tar.xz" node-v22.0.0-linux-x64
    export MOCK_NODE_TARBALL="$CASE/node.tar.xz"
    MOCK_NODE_SHA="$(sha256sum -- "$CASE/node.tar.xz" | awk '{print $1}')"
    export MOCK_NODE_SHA

    {
        printf 'git\tyes\tany\trepository operations\tcore\tdnf\tgit\n'
        printf 'node\tno\tany\tNode runtime\tnode,markdown\ttarball\tlts\n'
        printf 'npm\tno\tany\tnpm\tnode,markdown\tprovided\tnode\n'
        printf 'prettier\tno\tany\tMarkdown formatting\tmarkdown\tnpm\tprettier\n'
    } >"$REQUIREMENTS"

    run_provision --apply --groups markdown --rc "$RC" --yes
    assert_status 0 "Node install succeeds"
    assert_file "Node LTS is installed behind current" "$HOME_DIR/.local/node/current/bin/node"
    assert_eq "current switches to the resolved Node version" \
        "$HOME_DIR/.local/node/v22.0.0" "$(readlink "$HOME_DIR/.local/node/current")"
    assert_log_contains "npm CLIs use the Node LTS npm" \
        "npm install --global --prefix $HOME_DIR/.local prettier"
    assert_eq "configure still runs last" "configure:" "$(tail -n1 "$LOG")"
}

test_opencode_installer_uses_no_modify_path() {
    new_case opencode-install
    {
        printf 'git\tyes\tany\trepository operations\tcore\tdnf\tgit\n'
        printf 'opencode\tyes\tany\tharness\tcore\topencode\tlatest\n'
    } >"$REQUIREMENTS"

    run_provision --apply --groups core --rc "$RC" --yes
    assert_status 0 "OpenCode install succeeds"
    assert_file "OpenCode is installed under HOME" "$HOME_DIR/.opencode/bin/opencode"
    assert_log_contains "V2 installer is used" "curl https://opencode.ai/v2/install"
    assert_log_contains "official installer receives --no-modify-path" "opencode-installer --no-modify-path"
    assert_eq "configure still runs last" "configure:" "$(tail -n1 "$LOG")"
}

test_rust_group_installs_stable() {
    new_case rust-install
    {
        printf 'git\tyes\tany\trepository operations\tcore\tdnf\tgit\n'
        printf 'cargo\tno\tany\tRust toolchain\trust\trustup\tstable\n'
        printf 'rustfmt\tno\tany\tRust formatting\trust\tprovided\trustup\n'
    } >"$REQUIREMENTS"

    run_provision --apply --groups rust --rc "$RC" --yes
    assert_status 0 "Rust apply succeeds"
    assert_log_contains "rustup updates stable" "rustup update stable"
    assert_eq "configure still runs last" "configure:" "$(tail -n1 "$LOG")"
}

test_dotnet_group_installs_lts() {
    new_case dotnet-install
    {
        printf 'git\tyes\tany\trepository operations\tcore\tdnf\tgit\n'
        printf 'dotnet\tno\tany\t.NET toolchain\tdotnet\tdotnet-install\tlts\n'
    } >"$REQUIREMENTS"

    run_provision --apply --groups dotnet --rc "$RC" --yes
    assert_status 0 ".NET apply succeeds"
    assert_log_contains "dotnet-install receives channel and directory" \
        "dotnet-install --channel LTS --install-dir $HOME_DIR/.dotnet"
    assert_eq "configure still runs last" "configure:" "$(tail -n1 "$LOG")"
}

test_apply_installs_path_state_and_configure() {
    new_case apply
    printf 'git\tyes\tany\trepository operations\tcore\tdnf\tgit\n' >"$REQUIREMENTS"

    run_provision --apply --groups core --rc "$RC" --yes
    assert_status 0 "apply succeeds"
    assert_log_contains "apply preflights sudo" "sudo -v"
    assert_log_contains "apply installs dnf packages" "dnf install -y --refresh git"
    assert_log_contains "apply asks make for the CLI list" "make -s -C"
    assert_log_contains "apply installs the repository CLIs" "install"
    assert_file "repository CLI is installed in GOBIN" "$HOME_DIR/go/bin/fakecli"
    assert_file "versions state is written" "$STATE/versions.tsv"
    assert_file_contains "versions state records git" "$STATE/versions.tsv" "git"
    assert_file_contains "PATH block includes the stack scripts" "$RC" "tools/scripts/stack"
    assert_file_contains "PATH block includes the repo scripts" "$RC" "tools/scripts/repos"
    assert_file_contains "PATH block includes the file scripts" "$RC" "tools/scripts/files"
    assert_file_contains "PATH block includes the Go toolchain" "$RC" "$HOME_DIR/.local/go/current/bin"
    assert_file_contains "PATH block includes GOBIN" "$RC" "$HOME_DIR/go/bin"
    assert_file_not_contains "PATH block must not register tools/scripts/lib" "$RC" "tools/scripts/lib"
    assert_file_not_contains "legacy register.sh marker is absent" "$RC" "register.sh"
    assert_eq "configure runs last with no arguments" "configure:" "$(tail -n1 "$LOG")"
    assert_contains "apply reports completion" "Provisioning complete."

    local backups_before
    backups_before="$(backup_count)"
    : >"$LOG"
    run_provision --apply --groups core --rc "$RC" --yes
    assert_status 0 "second apply succeeds"
    assert_contains "second apply reuses the managed block" "already current"
    assert_eq "second apply does not add a backup" "$backups_before" "$(backup_count)"
}

test_sudo_preflight_failure_changes_nothing() {
    new_case sudo-fail
    printf 'git\tyes\tany\trepository operations\tcore\tdnf\tgit\n' >"$REQUIREMENTS"
    export MOCK_SUDO_V_FAIL=1

    run_provision --apply --groups core --rc "$RC" --yes
    assert_status 1 "failed sudo preflight aborts apply"
    assert_log_contains "sudo preflight was attempted" "sudo -v"
    assert_log_not_contains "no packages are installed after a failed preflight" "dnf install"
    assert_missing "no startup file is written after a failed preflight" "$RC"
    assert_log_not_contains "configure is skipped after a failed preflight" "configure:"
}

test_repo_cli_failure_skips_configure() {
    new_case repo-cli-fail
    printf 'git\tyes\tany\trepository operations\tcore\tdnf\tgit\n' >"$REQUIREMENTS"
    export MOCK_MAKE_INSTALL_FAIL=1

    run_provision --apply --groups core --rc "$RC" --yes
    assert_status 1 "repository CLI failure aborts apply"
    assert_log_not_contains "configure is skipped after an install failure" "configure:"
    assert_missing "PATH is not registered after an install failure" "$RC"
    assert_missing "versions are not recorded after an install failure" "$STATE/versions.tsv"
}

test_configure_failure_is_reported() {
    new_case configure-fail
    printf 'git\tyes\tany\trepository operations\tcore\tdnf\tgit\n' >"$REQUIREMENTS"
    export MOCK_CONFIGURE_FAIL=1

    run_provision --apply --groups core --rc "$RC" --yes
    assert_status 1 "configure failure makes apply exit nonzero"
    assert_contains "configure failure prints the rerun hint" "Re-run:"
    assert_file "installed PATH is left intact after configure failure" "$RC"
    assert_file "installed state is left intact after configure failure" "$STATE/versions.tsv"
    assert_eq "configure is still the last action" "configure:" "$(tail -n1 "$LOG")"
}

test_path_migration_backup_and_unregister() {
    new_case path
    printf 'git\tyes\tany\trepository operations\tcore\tdnf\tgit\n' >"$REQUIREMENTS"
    {
        printf 'export EDITOR=vim\n'
        printf '%s\n' "export PATH=\"/opt/keep\":\"\$PATH\""
        printf '\n'
        printf '# >>> atesoglu tools (managed by tools/scripts/register.sh) >>>\n'
        printf '%s\n' "export PATH=\"/old/tools/scripts\":\"\$PATH\""
        printf '# <<< atesoglu tools <<<\n'
    } >"$RC"
    cp -- "$RC" "$CASE/original-bashrc"

    run_provision --register-path --rc "$RC"
    assert_status 0 "register-path migrates the legacy block"
    assert_file_contains "managed block is present" "$RC" "# >>> atesoglu provision"
    assert_file_not_contains "legacy register.sh block is removed" "$RC" "register.sh"
    assert_file_contains "unrelated rc content is preserved" "$RC" "export EDITOR=vim"
    assert_eq "first edit creates one backup" "1" "$(backup_count)"
    local backup_file
    backup_file="$(find "$STATE/backups" -type f -name bashrc | head -n1)"
    if cmp -s "$CASE/original-bashrc" "$backup_file"; then
        pass "backup matches the pre-edit rc file"
    else
        fail "backup matches the pre-edit rc file" "backup: $backup_file"
    fi

    : >"$LOG"
    run_provision --register-path --rc "$RC"
    assert_status 0 "repeated register-path succeeds"
    assert_contains "repeated register-path is a no-op" "already current"
    assert_eq "repeated register-path does not add a backup" "1" "$(backup_count)"

    run_provision --unregister-path --dry-run --rc "$RC"
    assert_status 0 "unregister dry-run succeeds"
    assert_contains "unregister dry-run reports the plan" "Would remove"
    assert_file_contains "unregister dry-run leaves the block in place" "$RC" "# >>> atesoglu provision"

    run_provision --unregister-path --rc "$RC"
    assert_status 0 "unregister succeeds"
    assert_file_not_contains "unregister removes the managed block" "$RC" "# >>> atesoglu provision"
    assert_file_not_contains "unregister removes the legacy block" "$RC" "register.sh"
    assert_file_contains "unregister preserves unrelated rc content" "$RC" "export EDITOR=vim"
    assert_eq "unregister creates a backup" "2" "$(backup_count)"
}

test_microsoft_repositories() {
    new_case microsoft
    {
        printf 'git\tyes\tany\trepository operations\tcore\tdnf\tgit\n'
        printf 'az\tno\tany\tAzure workflows\tazure,repos\tdnf\tazure-cli\n'
        printf 'code\tno\tany\tVS Code editor\teditor\tmicrosoft\tcode\n'
    } >"$REQUIREMENTS"

    run_provision --apply --groups azure,editor --rc "$RC" --yes
    assert_status 0 "apply with azure and editor succeeds"
    assert_log_contains "Fedora's Azure CLI is installed with the dnf packages" "dnf install -y --refresh git azure-cli"
    assert_log_contains "Microsoft signing key is imported for VS Code" "rpm --import https://packages.microsoft.com/keys/microsoft.asc"
    assert_log_contains "VS Code repository is added" "microsoft-vscode.repo"
    assert_log_not_contains "the obsolete Microsoft Azure CLI repository is not used" "microsoft-azure-cli.repo"
    assert_log_contains "VS Code is installed from the repository" "dnf install -y --refresh code"
    assert_contains "installed VS Code version is reported" "1.99.0"
    assert_eq "configure still runs last" "configure:" "$(tail -n1 "$LOG")"
}

test_vscode_tarball_fallback() {
    new_case vscode-fallback
    printf 'git\tyes\tany\trepository operations\tcore\tdnf\tgit\n' >"$REQUIREMENTS"
    printf 'code\tno\tany\tVS Code editor\teditor\tmicrosoft\tcode\n' >>"$REQUIREMENTS"
    export MOCK_REPO_UNAVAILABLE=1

    mkdir -p "$CASE/code-fixture/code/bin"
    cat >"$CASE/code-fixture/code/bin/code" <<'EOF'
#!/bin/sh
printf '1.99.0\n'
EOF
    chmod +x "$CASE/code-fixture/code/bin/code"
    tar -C "$CASE/code-fixture" -czf "$CASE/code.tar.gz" code
    export MOCK_CODE_TARBALL="$CASE/code.tar.gz"

    run_provision --apply --groups editor --rc "$RC" --yes
    assert_status 0 "apply falls back to the VS Code tarball"
    assert_contains "fallback is reported" "using the official tarball"
    assert_file "tarball install creates the code binary" "$HOME_DIR/.local/share/code/bin/code"
    assert_file "tarball install links code into ~/.local/bin" "$HOME_DIR/.local/bin/code"
    assert_contains "fallback reports the installed version" "1.99.0"
    assert_log_not_contains "fallback does not install the VS Code RPM" "dnf install -y --refresh code"
}

test_go_symlink_switch() {
    new_case go-switch
    {
        printf 'git\tyes\tany\trepository operations\tcore\tdnf\tgit\n'
        printf 'go\tyes\tany\tGo toolchain\tcore\ttarball\tlatest\n'
    } >"$REQUIREMENTS"

    mkdir -p "$HOME_DIR/.local/go/1.26.0/bin" "$HOME_DIR/.local/go/1.27.5/bin"
    cp -- "$BIN/go" "$HOME_DIR/.local/go/1.26.0/bin/go"
    cp -- "$BIN/go" "$HOME_DIR/.local/go/1.27.5/bin/go"
    ln -s "$HOME_DIR/.local/go/1.26.0" "$HOME_DIR/.local/go/current"

    run_provision --apply --groups core --rc "$RC" --yes
    assert_status 0 "Go apply succeeds"
    assert_eq "current symlink switches to the resolved Go version" \
        "$HOME_DIR/.local/go/1.27.5" "$(readlink "$HOME_DIR/.local/go/current")"
    assert_log_not_contains "cached Go target is not downloaded again" "go1.27.5.linux-amd64.tar.gz"
    assert_file_contains "Go version is recorded" "$STATE/versions.tsv" "go"
}

test_auth_missing_cli() {
    new_case auth-missing
    printf 'git\tyes\tany\trepository operations\tcore\tdnf\tgit\n' >"$REQUIREMENTS"

    # A minimal PATH keeps any host-installed gh out of reach.
    invoke "$MIN_BIN" --auth gh
    assert_status 1 "auth fails when the CLI is missing"
    assert_contains "auth names the missing CLI" "gh is not installed"
}

test_auth_routing_interactive() {
    if ! command -v script >/dev/null 2>&1; then
        pass "auth routing skipped (script not installed)"
        return 0
    fi

    new_case auth-routing
    printf 'git\tyes\tany\trepository operations\tcore\tdnf\tgit\n' >"$REQUIREMENTS"
    export MOCK_GH_AUTH_STATUS=1 MOCK_AZ_AUTH_STATUS=1 MOCK_OPENCODE_AUTH_STATUS=1

    run_provision_tty --auth all
    assert_status 0 "interactive auth routing succeeds"
    assert_log_contains "gh login is routed" "gh auth login"
    assert_log_contains "az login is routed" "az login"
    assert_log_contains "OpenCode login is routed" "opencode auth login"
}

# Run -------------------------------------------------------------------------

test_check_passes_with_mocks
test_check_groups_are_independent
test_shared_group_rows_are_selectable
test_check_fails_for_missing_required
test_check_fails_for_old_version
test_rejects_unsupported_platform
test_rejects_malformed_tsv
test_rejects_invalid_min_version
test_rejects_unsupported_source
test_rejects_unknown_group
test_rejects_no_register_path
test_dry_run_changes_nothing
test_markdown_group_pulls_node
test_node_install_and_npm_clis
test_opencode_installer_uses_no_modify_path
test_rust_group_installs_stable
test_dotnet_group_installs_lts
test_apply_installs_path_state_and_configure
test_sudo_preflight_failure_changes_nothing
test_repo_cli_failure_skips_configure
test_configure_failure_is_reported
test_path_migration_backup_and_unregister
test_microsoft_repositories
test_vscode_tarball_fallback
test_go_symlink_switch
test_auth_missing_cli
test_auth_routing_interactive

printf '\n%d passed, %d failed\n' "$PASS" "$FAIL"
if ((FAIL > 0)); then
    printf 'failed: %s\n' "${FAILED_NAMES[*]}" >&2
    exit 1
fi
