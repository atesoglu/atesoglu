#!/usr/bin/env bash
# shellcheck source-path=SCRIPTDIR
# shellcheck disable=SC2034  # state shared with lib/common.sh and provision.sh
# Provisioning logic for tools/provision/provision.sh.
#
# Sourced by provision.sh and by the isolated tests. The library performs no
# work until main() is called.

if [[ -n "${_ATESOGLU_PROVISION_SH:-}" ]]; then
    return 0
fi
_ATESOGLU_PROVISION_SH=1

PROVISION_DIR="$(cd -- "$(dirname -- "$(readlink -f -- "${BASH_SOURCE[0]}")")/.." && pwd -P)"
REPO_ROOT="${REPO_ROOT:-$(cd -- "$PROVISION_DIR/../.." && pwd -P)}"
REQUIREMENTS_FILE="${PROVISION_REQUIREMENTS_FILE:-$PROVISION_DIR/requirements.tsv}"
STATE_DIR="${PROVISION_STATE_DIR:-${XDG_STATE_HOME:-$HOME/.local/state}/atesoglu-provision}"
STATE_FILE="$STATE_DIR/versions.tsv"
BACKUP_ROOT="$STATE_DIR/backups"

SUDO="${PROVISION_SUDO:-sudo}"
CONFIGURE_CMD="${PROVISION_CONFIGURE_CMD:-$REPO_ROOT/tools/opencode/configure.sh}"
OS_RELEASE="${PROVISION_OS_RELEASE:-/etc/os-release}"
MICROSOFT_REPO_DIR="${PROVISION_MICROSOFT_REPO_DIR:-/etc/yum.repos.d}"

GO_INSTALL_ROOT="${PROVISION_GO_ROOT:-$HOME/.local/go}"
NODE_INSTALL_ROOT="${PROVISION_NODE_ROOT:-$HOME/.local/node}"
DOTNET_INSTALL_ROOT="${PROVISION_DOTNET_ROOT:-$HOME/.dotnet}"
OPENCODE_INSTALL_ROOT="$HOME/.opencode"

BEGIN_MARKER="# >>> atesoglu provision (managed by tools/provision/provision.sh) >>>"
END_MARKER="# <<< atesoglu provision <<<"
LEGACY_BEGIN_MARKER="# >>> atesoglu tools (managed by tools/scripts/register.sh) >>>"
LEGACY_END_MARKER="# <<< atesoglu tools <<<"

MODE="check"
DRY_RUN=0
ASSUME_YES=0
GROUPS_CSV=""
AUTH_MODE=""
RC_OVERRIDE=""
RC_FILE=""
SELECTED_GROUPS=()
SEL_INDICES=()
CHECK_FAILURES=0
REQUIREMENTS_LOADED=0
RESOLVED_GO_VERSION=""
RESOLVED_NODE_VERSION=""

usage() {
    cat <<'EOF'
Usage: tools/provision/provision.sh [OPTION]

Check or install the machine-level development environment.

Modes:
  (no option)                 Check every selected dependency
  --check                     Same as no option
  --apply                     Install/update all groups, the repository Go
                              CLIs, the managed PATH block, then run
                              tools/opencode/configure.sh with no arguments
  --apply --dry-run           Print the resolved plan; change nothing
  --register-path             Repair the managed PATH block only
  --unregister-path           Remove managed and legacy PATH blocks
  --auth gh|az|opencode|all   Report auth and run the missing interactive logins

Options:
  --groups LIST               Comma-separated groups (core, workflow, markdown,
                              cpp, azure, editor, go, dotnet, node, rust, stack,
                              repos). --apply always includes core.
  --rc FILE                   Bash startup file to edit (default: ~/.bashrc)
  --yes                       Non-interactive apply and PATH edits
  -h, --help                  Show this help

Only --apply changes the machine. Provisioning is Fedora-first, user-local for
toolchains, and must be run by a human because it may use sudo.
EOF
}

parse_args() {
    local mode_set=0

    while (($# > 0)); do
        case "$1" in
        --check)
            ((mode_set == 0)) || die "Choose one of --check, --apply, --register-path, --unregister-path, or --auth."
            MODE="check"
            mode_set=1
            ;;
        --apply)
            ((mode_set == 0)) || die "Choose one of --check, --apply, --register-path, --unregister-path, or --auth."
            MODE="apply"
            mode_set=1
            ;;
        --register-path)
            ((mode_set == 0)) || die "Choose one of --check, --apply, --register-path, --unregister-path, or --auth."
            MODE="register"
            mode_set=1
            ;;
        --unregister-path)
            ((mode_set == 0)) || die "Choose one of --check, --apply, --register-path, --unregister-path, or --auth."
            MODE="unregister"
            mode_set=1
            ;;
        --auth)
            (($# >= 2)) || die "--auth requires gh, az, opencode, or all."
            ((mode_set == 0)) || die "Choose one of --check, --apply, --register-path, --unregister-path, or --auth."
            MODE="auth"
            AUTH_MODE="$2"
            mode_set=1
            shift
            ;;
        --groups)
            (($# >= 2)) || die "--groups requires a comma-separated value."
            GROUPS_CSV="$2"
            shift
            ;;
        --rc)
            (($# >= 2)) || die "--rc requires a file path."
            RC_OVERRIDE="$2"
            shift
            ;;
        --dry-run) DRY_RUN=1 ;;
        --yes) ASSUME_YES=1 ;;
        --no-register-path)
            die "--no-register-path is not supported; --apply always registers PATH."
            ;;
        -h | --help)
            usage
            exit 0
            ;;
        *)
            usage >&2
            die "Unknown option: $1"
            ;;
        esac
        shift
    done

    if [[ "$MODE" == "check" || "$MODE" == "auth" ]]; then
        ((DRY_RUN == 0)) || die "--dry-run is only valid with --apply, --register-path, or --unregister-path."
    fi
    if [[ "$MODE" == "auth" ]]; then
        [[ -z "$GROUPS_CSV" ]] || die "--groups is not valid with --auth."
        case "$AUTH_MODE" in
        gh | az | opencode | all) ;;
        *) die "--auth must be one of: gh, az, opencode, all." ;;
        esac
    fi
    if [[ "$MODE" == "register" || "$MODE" == "unregister" ]]; then
        [[ -z "$GROUPS_CSV" ]] || die "--groups is not valid with --register-path or --unregister-path."
    fi
}

check_platform() {
    local os_id="" os_like="" arch

    [[ -r "$OS_RELEASE" ]] || fail "Cannot read $OS_RELEASE."
    os_id="$(awk -F= '$1 == "ID" { gsub(/"/, "", $2); print $2; exit }' "$OS_RELEASE")"
    os_like="$(awk -F= '$1 == "ID_LIKE" { gsub(/"/, "", $2); print $2; exit }' "$OS_RELEASE")"
    if [[ "$os_id" != "fedora" && "$os_like" != *fedora* ]]; then
        fail "Provisioning targets Fedora; detected ID=${os_id:-unknown} ID_LIKE=${os_like:-none}."
    fi

    arch="$(uname -m)"
    case "$arch" in
    x86_64 | amd64) ;;
    aarch64 | arm64) ;;
    *) fail "Unsupported architecture: $arch" ;;
    esac
}

ensure_requirements() {
    if ((REQUIREMENTS_LOADED == 0)); then
        read_requirements "$REQUIREMENTS_FILE"
        REQUIREMENTS_LOADED=1
    fi
}

all_groups() {
    local index group
    local -A seen=()
    local -a groups=()

    for index in "${!REQ_GROUPS[@]}"; do
        IFS=',' read -r -a parts <<<"${REQ_GROUPS[$index]}"
        for group in "${parts[@]}"; do
            group="${group// /}"
            [[ -n "$group" ]] || continue
            if [[ -z "${seen[$group]:-}" ]]; then
                seen["$group"]=1
                groups+=("$group")
            fi
        done
    done
    printf '%s\n' "${groups[@]}"
}

resolve_groups() {
    local requested=() group valid=0 candidate
    local -A known=()

    ensure_requirements
    while IFS= read -r group; do
        [[ -n "$group" ]] && known["$group"]=1
    done < <(all_groups)

    if [[ -z "$GROUPS_CSV" ]]; then
        mapfile -t requested < <(all_groups)
    else
        IFS=',' read -r -a requested <<<"$GROUPS_CSV"
    fi

    SELECTED_GROUPS=()
    for group in "${requested[@]}"; do
        group="${group// /}"
        [[ -n "$group" ]] || continue
        [[ -n "${known[$group]:-}" ]] || die "Unknown provisioning group: $group"
        valid=1
        [[ " ${SELECTED_GROUPS[*]:-} " == *" $group "* ]] && continue
        SELECTED_GROUPS+=("$group")
    done
    ((valid == 1)) || die "No provisioning groups selected."

    if [[ "$MODE" == "apply" ]]; then
        if [[ " ${SELECTED_GROUPS[*]} " != *" core "* ]]; then
            SELECTED_GROUPS=("core" "${SELECTED_GROUPS[@]}")
        fi
    fi

    # core always comes first when selected so tests and logs are stable.
    local -a ordered=()
    if [[ " ${SELECTED_GROUPS[*]} " == *" core "* ]]; then
        ordered+=(core)
    fi
    for candidate in "${SELECTED_GROUPS[@]}"; do
        [[ -n "$candidate" ]] || continue
        [[ "$candidate" == "core" ]] && continue
        [[ " ${ordered[*]:-} " == *" $candidate "* ]] && continue
        ordered+=("$candidate")
    done
    SELECTED_GROUPS=("${ordered[@]}")
}

requirement_in_selected_group() {
    local group_field="$1"
    local group
    IFS=',' read -r -a parts <<<"$group_field"
    for group in "${parts[@]}"; do
        group="${group// /}"
        [[ -n "$group" ]] || continue
        [[ " ${SELECTED_GROUPS[*]} " == *" $group "* ]] && return 0
    done
    return 1
}

select_requirements() {
    local index

    ensure_requirements
    SEL_INDICES=()
    for index in "${!REQ_COMMANDS[@]}"; do
        if requirement_in_selected_group "${REQ_GROUPS[$index]}"; then
            SEL_INDICES+=("$index")
        fi
    done
    ((${#SEL_INDICES[@]} > 0)) || die "No requirements matched the selected groups."
}

selected_command() {
    local want="$1" index
    for index in "${SEL_INDICES[@]}"; do
        [[ "${REQ_COMMANDS[$index]}" == "$want" ]] && return 0
    done
    return 1
}

check_requirement_version() {
    local command="$1" min_version="$2"
    local version parsed

    [[ "$min_version" == "any" ]] && return 0
    version="$(command_version "$command")"
    parsed="$(parse_version "$version")"
    [[ -n "$parsed" ]] || return 1
    version_ge "$parsed" "$min_version"
}

check_requirements() {
    local index command required min_version group source version
    local failures=0

    info "Dependencies (${SELECTED_GROUPS[*]})"
    for index in "${SEL_INDICES[@]}"; do
        command="${REQ_COMMANDS[$index]}"
        required="${REQ_REQUIRED[$index]}"
        min_version="${REQ_MIN_VERSIONS[$index]}"
        group="${REQ_GROUPS[$index]}"
        source="${REQ_SOURCES[$index]}"

        if ! have "$command"; then
            if [[ "$source" == "provided" ]]; then
                err "$command (group $group): missing; provided by ${REQ_SPECS[$index]}"
            else
                err "$command (group $group): missing; source ${REQ_SOURCES[$index]}:${REQ_SPECS[$index]}"
            fi
            failures=$((failures + 1))
            continue
        fi

        if ! check_requirement_version "$command" "$min_version"; then
            version="$(command_version "$command")"
            err "$command (group $group): $version is older than $min_version"
            failures=$((failures + 1))
            continue
        fi

        version="$(command_version "$command" | head -n1)"
        if [[ -z "$version" ]]; then
            version="present"
        fi
        ok "$command (group $group, $required): $version"
    done

    return "$failures"
}

expected_path_block() {
    local go_bin="$1"
    local path

    printf '%s\n' "$BEGIN_MARKER"
    for path in \
        "$REPO_ROOT/tools/scripts/stack" \
        "$REPO_ROOT/tools/scripts/repos" \
        "$REPO_ROOT/tools/scripts/files" \
        "$GO_INSTALL_ROOT/current/bin" \
        "$NODE_INSTALL_ROOT/current/bin" \
        "$HOME/.cargo/bin" \
        "$DOTNET_INSTALL_ROOT" \
        "$DOTNET_INSTALL_ROOT/tools" \
        "$OPENCODE_INSTALL_ROOT/bin" \
        "$HOME/.local/bin" \
        "$go_bin"; do
        printf 'export PATH=%q:"%s"\n' "$path" "\$PATH"
    done
    printf '%s\n' "$END_MARKER"
}

resolve_rc_file() {
    if [[ -n "$RC_OVERRIDE" ]]; then
        expand_path "$RC_OVERRIDE"
        return 0
    fi

    case "${SHELL:-}" in
    */zsh | */fish)
        fail "Only bash PATH registration is supported. Re-run with --rc FILE or add the paths manually."
        ;;
    esac
    printf '%s\n' "$HOME/.bashrc"
}

rc_writable() {
    local rc="$1" parent
    parent="$(dirname -- "$rc")"
    if [[ -e "$rc" ]]; then
        [[ -f "$rc" && -w "$rc" ]]
        return
    fi
    [[ -d "$parent" && -w "$parent" ]]
}

strip_one_block() {
    local source="$1" destination="$2" begin="$3" end="$4"
    awk -v begin="$begin" -v end="$end" '
        $0 == begin { inside = 1; next }
        $0 == end { inside = 0; next }
        !inside
    ' "$source" >"$destination"
}

extract_block() {
    local source="$1" begin="$2" end="$3"
    awk -v begin="$begin" -v end="$end" '
        $0 == begin { inside = 1 }
        inside { print }
        $0 == end { inside = 0 }
    ' "$source"
}

backup_rc() {
    local rc="$1" stamp="$2" backup_dir
    [[ -f "$rc" ]] || return 0
    backup_dir="$BACKUP_ROOT/$stamp"
    ensure_dir "$backup_dir"
    cp -p -- "$rc" "$backup_dir/$(basename -- "$rc")"
    printf '%s\n' "$backup_dir"
}

write_path_block() {
    local rc="$1" go_bin="$2"
    local stripped managed expected source_rc stamp backup_dir tmp
    make_temp_dir "atesoglu-provision-path"
    stripped="$TEMP_DIR/stripped"
    managed="$TEMP_DIR/managed"
    expected="$TEMP_DIR/expected"
    expected_path_block "$go_bin" >"$expected"

    source_rc="$rc"
    if [[ ! -f "$rc" ]]; then
        if ((DRY_RUN)); then
            source_rc="/dev/null"
        else
            touch -- "$rc" 2>/dev/null || fail "Cannot create or write $rc"
        fi
    fi

    if [[ -f "$rc" ]] &&
        ! grep -qF -- "$LEGACY_BEGIN_MARKER" "$rc" &&
        extract_block "$rc" "$BEGIN_MARKER" "$END_MARKER" | diff -q - "$expected" >/dev/null 2>&1; then
        ok "Managed PATH block is already current in $rc"
        return 0
    fi

    if ((DRY_RUN)); then
        info "Would update the managed PATH block in $rc"
        sed 's/^/  /' "$expected"
        return 0
    fi

    strip_one_block "$source_rc" "$managed" "$BEGIN_MARKER" "$END_MARKER"
    strip_one_block "$managed" "$stripped" "$LEGACY_BEGIN_MARKER" "$LEGACY_END_MARKER"

    stamp="$(date -u +%Y%m%dT%H%M%SZ)-$$"
    backup_dir="$(backup_rc "$rc" "$stamp")"

    if [[ -s "$stripped" ]] && [[ -n "$(tail -c 1 -- "$stripped")" ]]; then
        printf '\n' >>"$stripped"
    fi
    {
        cat -- "$stripped"
        cat -- "$expected"
    } >"$TEMP_DIR/new-rc"

    tmp="$(mktemp "$(dirname -- "$rc")/.$(basename -- "$rc").XXXXXX")"
    cat -- "$TEMP_DIR/new-rc" >"$tmp"
    if [[ -f "$rc" ]]; then
        chmod --reference="$rc" "$tmp" 2>/dev/null || chmod 0644 "$tmp"
    else
        chmod 0644 "$tmp"
    fi
    mv -f -- "$tmp" "$rc"
    ok "Updated the managed PATH block in $rc"
    if [[ -n "$backup_dir" ]]; then
        info "Backup: $backup_dir"
    fi
}

remove_path_blocks() {
    local rc="$1" work stripped tmp stamp backup_dir

    if [[ ! -f "$rc" ]]; then
        info "No startup file at $rc; nothing to unregister."
        return 0
    fi

    make_temp_dir "atesoglu-provision-unregister"
    work="$TEMP_DIR/work"
    stripped="$TEMP_DIR/stripped"
    strip_one_block "$rc" "$work" "$BEGIN_MARKER" "$END_MARKER"
    strip_one_block "$work" "$stripped" "$LEGACY_BEGIN_MARKER" "$LEGACY_END_MARKER"

    if cmp -s "$rc" "$stripped"; then
        ok "No managed PATH blocks found in $rc"
        return 0
    fi

    if ((DRY_RUN)); then
        info "Would remove managed PATH blocks from $rc"
        return 0
    fi

    stamp="$(date -u +%Y%m%dT%H%M%SZ)-$$"
    backup_dir="$(backup_rc "$rc" "$stamp")"
    tmp="$(mktemp "$(dirname -- "$rc")/.$(basename -- "$rc").XXXXXX")"
    cat -- "$stripped" >"$tmp"
    chmod --reference="$rc" "$tmp" 2>/dev/null || chmod 0644 "$tmp"
    mv -f -- "$tmp" "$rc"
    ok "Removed managed PATH blocks from $rc"
    if [[ -n "$backup_dir" ]]; then
        info "Backup: $backup_dir"
    fi
}

check_path() {
    local rc="$1" go_bin="$2" expected actual

    make_temp_dir "atesoglu-provision-check"
    if [[ ! -f "$rc" ]]; then
        err "Startup file is missing: $rc"
        return 1
    fi
    if grep -qF -- "$LEGACY_BEGIN_MARKER" "$rc"; then
        err "$rc still contains the legacy register.sh PATH block"
        return 1
    fi
    if ! grep -qF -- "$BEGIN_MARKER" "$rc"; then
        err "$rc is missing the managed PATH block"
        return 1
    fi

    expected_path_block "$go_bin" >"$TEMP_DIR/expected-path"
    extract_block "$rc" "$BEGIN_MARKER" "$END_MARKER" >"$TEMP_DIR/actual-path"
    expected="$TEMP_DIR/expected-path"
    actual="$TEMP_DIR/actual-path"
    if ! diff -q "$expected" "$actual" >/dev/null 2>&1; then
        err "$rc has a stale managed PATH block"
        return 1
    fi
    ok "Managed PATH block is current in $rc"
}

resolve_go_bin() {
    local gobin="" gopath=""
    if have go; then
        gobin="$(GOENV=off go env GOBIN 2>/dev/null || true)"
        if [[ -z "$gobin" ]]; then
            gopath="$(GOENV=off go env GOPATH 2>/dev/null || true)"
            gopath="${gopath%%:*}"
            gobin="${gopath:-$HOME/go}/bin"
        fi
    else
        gobin="$HOME/go/bin"
    fi
    printf '%s\n' "$(expand_path "$gobin")"
}

ensure_dir() {
    local dir="$1"
    if [[ ! -d "$dir" ]]; then
        if ((DRY_RUN)); then
            info "Would create directory $dir"
        else
            mkdir -p -- "$dir" || fail "Cannot create $dir"
        fi
    fi
}

go_arch() {
    case "$(uname -m)" in
    x86_64 | amd64) printf 'amd64\n' ;;
    aarch64 | arm64) printf 'arm64\n' ;;
    *) fail "Unsupported architecture: $(uname -m)" ;;
    esac
}

node_arch() {
    case "$(uname -m)" in
    x86_64 | amd64) printf 'x64\n' ;;
    aarch64 | arm64) printf 'arm64\n' ;;
    *) fail "Unsupported architecture: $(uname -m)" ;;
    esac
}

vscode_arch() {
    case "$(uname -m)" in
    x86_64 | amd64) printf 'linux-x64\n' ;;
    aarch64 | arm64) printf 'linux-arm64\n' ;;
    *) fail "Unsupported architecture: $(uname -m)" ;;
    esac
}

download_file() {
    local url="$1" destination="$2"
    run curl -fL --retry 3 --connect-timeout 20 -o "$destination" "$url"
}

latest_go_version() {
    local version
    have curl || return 1
    have jq || return 1
    version="$(curl -fsSL --max-time 30 'https://go.dev/dl/?mode=json' | jq -r '.[0].version // empty')" || return 1
    [[ "$version" =~ ^go[0-9]+\.[0-9]+\.[0-9]+$ ]] || return 1
    printf '%s\n' "${version#go}"
}

latest_go_sha256() {
    local version="$1" filename sha
    filename="go${version}.linux-$(go_arch).tar.gz"
    sha="$(curl -fsSL --max-time 30 'https://go.dev/dl/?mode=json' |
        jq -r --arg file "$filename" '.[0].files[] | select(.filename == $file) | .sha256 // empty')" || return 1
    [[ "$sha" =~ ^[0-9a-f]{64}$ ]] || return 1
    printf '%s\n' "$sha"
}

latest_node_lts() {
    local version
    have curl || return 1
    have jq || return 1
    version="$(curl -fsSL --max-time 30 https://nodejs.org/dist/index.json |
        jq -r '[.[] | select(.lts != false)][0].version // empty')" || return 1
    [[ "$version" =~ ^v[0-9]+\.[0-9]+\.[0-9]+$ ]] || return 1
    printf '%s\n' "$version"
}

install_opencode() {
    selected_command opencode || return 0
    info "Installing or updating OpenCode"
    if ((DRY_RUN)); then
        info "Would run the official OpenCode installer with --no-modify-path"
        return 0
    fi
    # OpenCode 1 and 2 have separate installers. The unversioned URL installs
    # the 1.x line and overwrites the 2.x binary, so always use the V2 path.
    curl -fsSL --retry 3 https://opencode.ai/v2/install | bash -s -- --no-modify-path ||
        fail "OpenCode installer failed."
    [[ -x "$OPENCODE_INSTALL_ROOT/bin/opencode" ]] || fail "Expected $OPENCODE_INSTALL_ROOT/bin/opencode after install."
    export PATH="$OPENCODE_INSTALL_ROOT/bin:$PATH"
}

install_go() {
    local version sha filename target archive
    selected_command go || return 0
    info "Installing or updating the Go toolchain"
    version="$(latest_go_version)" || fail "Could not resolve the latest Go release."
    target="$GO_INSTALL_ROOT/$version"
    if ((DRY_RUN)); then
        info "Would install Go $version into $target and switch $GO_INSTALL_ROOT/current"
        return 0
    fi
    ensure_dir "$GO_INSTALL_ROOT"
    if [[ ! -x "$target/bin/go" ]]; then
        sha="$(latest_go_sha256 "$version")" || fail "Could not resolve the Go checksum."
        filename="go${version}.linux-$(go_arch).tar.gz"
        make_temp_dir "atesoglu-provision-go"
        archive="$TEMP_DIR/$filename"
        download_file "https://go.dev/dl/$filename" "$archive"
        [[ "$(sha256_file "$archive")" == "$sha" ]] || fail "Go checksum mismatch for $filename"
        mkdir -p -- "$TEMP_DIR/extract"
        tar -C "$TEMP_DIR/extract" -xzf "$archive"
        rm -rf -- "$target"
        mv -- "$TEMP_DIR/extract/go" "$target"
    fi
    ln -sfn "$target" "$GO_INSTALL_ROOT/current"
    export PATH="$GO_INSTALL_ROOT/current/bin:$PATH"
    ok "Go $version is active at $GO_INSTALL_ROOT/current"
}

install_go_tools() {
    local index spec go_bin found=0
    local -a modules=()
    for index in "${SEL_INDICES[@]}"; do
        [[ "${REQ_SOURCES[$index]}" == "go-install" ]] || continue
        found=1
        modules+=("${REQ_SPECS[$index]}")
    done
    ((found == 1)) || return 0

    info "Installing Go-installed tools"
    if ((DRY_RUN)); then
        info "Would run go install for: ${modules[*]}"
        return 0
    fi
    go_bin="$(resolve_go_bin)"
    ensure_dir "$go_bin"
    have go || fail "go is required to install ${modules[*]}"
    for spec in "${modules[@]}"; do
        GOBIN="$go_bin" go install "$spec" || fail "go install $spec failed."
    done
    export PATH="$go_bin:$PATH"
    ok "Go-installed tools are active in $go_bin"
}

install_node() {
    local version filename target archive checksums expected
    selected_command node || return 0
    info "Installing or updating the Node.js LTS toolchain"
    version="$(latest_node_lts)" || fail "Could not resolve the current Node.js LTS release."
    target="$NODE_INSTALL_ROOT/$version"
    if ((DRY_RUN)); then
        info "Would install Node.js $version into $target and switch $NODE_INSTALL_ROOT/current"
        return 0
    fi
    ensure_dir "$NODE_INSTALL_ROOT"
    if [[ ! -x "$target/bin/node" ]]; then
        filename="node-${version}-linux-$(node_arch).tar.xz"
        make_temp_dir "atesoglu-provision-node"
        archive="$TEMP_DIR/$filename"
        checksums="$TEMP_DIR/SHASUMS256.txt"
        download_file "https://nodejs.org/dist/${version}/SHASUMS256.txt" "$checksums"
        expected="$(awk -v file="$filename" '$2 == file { print $1; exit }' "$checksums")"
        [[ "$expected" =~ ^[0-9a-f]{64}$ ]] || fail "Node.js checksum is missing for $filename"
        download_file "https://nodejs.org/dist/${version}/${filename}" "$archive"
        [[ "$(sha256_file "$archive")" == "$expected" ]] || fail "Node.js checksum mismatch for $filename"
        rm -rf -- "$target"
        mkdir -p -- "$target"
        tar -C "$target" --strip-components=1 -xJf "$archive"
    fi
    ln -sfn "$target" "$NODE_INSTALL_ROOT/current"
    export PATH="$NODE_INSTALL_ROOT/current/bin:$PATH"
    ok "Node.js $version is active at $NODE_INSTALL_ROOT/current"
}

install_rust() {
    selected_command cargo || selected_command rustfmt || return 0
    info "Installing or updating Rust stable"
    if ((DRY_RUN)); then
        info "Would install rustup (if missing) and run rustup update stable with --no-modify-path"
        return 0
    fi
    if ! have rustup; then
        curl -fsSL --retry 3 https://sh.rustup.rs | sh -s -- -y --no-modify-path --profile default ||
            fail "rustup installer failed."
    fi
    export PATH="$HOME/.cargo/bin:$PATH"
    rustup update stable || fail "rustup update stable failed."
    ok "Rust stable is active at $HOME/.cargo/bin"
}

install_dotnet() {
    selected_command dotnet || return 0
    info "Installing or updating the .NET LTS SDK"
    if ((DRY_RUN)); then
        info "Would run dotnet-install.sh --channel LTS --install-dir $DOTNET_INSTALL_ROOT"
        return 0
    fi
    make_temp_dir "atesoglu-provision-dotnet"
    download_file https://dot.net/v1/dotnet-install.sh "$TEMP_DIR/dotnet-install.sh"
    bash "$TEMP_DIR/dotnet-install.sh" --channel LTS --install-dir "$DOTNET_INSTALL_ROOT" ||
        fail ".NET SDK installation failed."
    export PATH="$DOTNET_INSTALL_ROOT:$DOTNET_INSTALL_ROOT/tools:$PATH"
    ok ".NET LTS SDK is installed in $DOTNET_INSTALL_ROOT"
}

install_npm_clis() {
    local npm_bin="$NODE_INSTALL_ROOT/current/bin/npm"
    local index
    local -a packages=()
    for index in "${SEL_INDICES[@]}"; do
        [[ "${REQ_SOURCES[$index]}" == "npm" ]] || continue
        packages+=("${REQ_SPECS[$index]}")
    done
    ((${#packages[@]} > 0)) || return 0

    info "Installing or updating npm CLIs"
    if ((DRY_RUN)); then
        info "Would run npm install --global --prefix $HOME/.local ${packages[*]}"
        return 0
    fi
    [[ -x "$npm_bin" ]] || fail "npm is missing at $npm_bin"
    "$npm_bin" install --global --prefix "$HOME/.local" "${packages[@]}" ||
        fail "npm CLI installation failed."
    export PATH="$HOME/.local/bin:$PATH"
    ok "npm CLIs are installed in $HOME/.local/bin"
}

microsoft_repo_available() {
    local baseurl="$1"
    have curl || return 1
    curl -fsS --max-time 20 -o /dev/null "$baseurl/repodata/repomd.xml"
}

ensure_microsoft_repo() {
    local name="$1" baseurl="$2" repo_file tmp
    repo_file="$MICROSOFT_REPO_DIR/microsoft-$name.repo"

    if [[ -f "$repo_file" ]] && grep -qF "baseurl=$baseurl" "$repo_file"; then
        return 0
    fi
    if ((DRY_RUN)); then
        info "Would add the Microsoft $name repository at $repo_file"
        return 0
    fi

    run_sudo rpm --import https://packages.microsoft.com/keys/microsoft.asc
    make_temp_dir "atesoglu-provision-repo"
    tmp="$TEMP_DIR/$name.repo"
    cat >"$tmp" <<EOF
[$name]
name=Microsoft $name
baseurl=$baseurl
enabled=1
gpgcheck=1
gpgkey=https://packages.microsoft.com/keys/microsoft.asc
EOF
    run_sudo install -m 0644 "$tmp" "$repo_file"
}

install_code() {
    selected_command code || return 0
    local baseurl="https://packages.microsoft.com/yumrepos/vscode"
    local target="$HOME/.local/share/code"
    local archive="" url code_version
    info "Installing or updating VS Code"
    if ((DRY_RUN)); then
        info "Would install VS Code from the Microsoft repository, with the official tarball as fallback"
        return 0
    fi

    if microsoft_repo_available "$baseurl"; then
        ensure_microsoft_repo vscode "$baseurl"
        if run_sudo dnf install -y --refresh code; then
            code_version="$(code --version 2>/dev/null | head -n1 || true)"
            ok "VS Code ${code_version:-installed} is installed from the Microsoft repository"
            return 0
        fi
        warn "Microsoft repository install failed; falling back to the official VS Code tarball."
    else
        warn "Microsoft VS Code repository is unavailable; using the official tarball."
    fi

    url="https://code.visualstudio.com/sha/download?build=stable&os=$(vscode_arch)"
    make_temp_dir "atesoglu-provision-code"
    archive="$TEMP_DIR/code.tar.gz"
    download_file "$url" "$archive"
    rm -rf -- "$target"
    mkdir -p -- "$target"
    tar -C "$target" --strip-components=1 -xzf "$archive"
    ensure_dir "$HOME/.local/bin"
    ln -sfn "$target/bin/code" "$HOME/.local/bin/code"
    code_version="$("$HOME/.local/bin/code" --version 2>/dev/null | head -n1 || true)"
    ok "VS Code ${code_version:-installed} is installed in $target"
}

install_repo_go_clis() {
    local go_bin tool
    local -a tools=()

    info "Installing the repository Go CLIs"
    go_bin="$(resolve_go_bin)"
    if ((DRY_RUN)); then
        info "Would install $(find "$REPO_ROOT/tools/go/cmd" -mindepth 1 -maxdepth 1 -type d -printf '%f\n' | sort | tr '\n' ' ')"
        return 0
    fi
    ensure_dir "$go_bin"
    mapfile -t tools < <(make -s -C "$REPO_ROOT/tools/go" list)
    ((${#tools[@]} > 0)) || fail "No Go CLIs were discovered under tools/go/cmd."
    GOBIN="$go_bin" make -C "$REPO_ROOT/tools/go" install || fail "Repository Go CLI installation failed."
    for tool in "${tools[@]}"; do
        [[ -x "$go_bin/$tool" ]] || fail "Expected $go_bin/$tool after make install."
    done
    export PATH="$go_bin:$PATH"
    ok "Installed ${tools[*]} into $go_bin"
}

write_versions_state() {
    local index command version tmp
    ((DRY_RUN)) && return 0
    ensure_dir "$STATE_DIR"
    tmp="$(mktemp "$STATE_DIR/.versions.XXXXXX")"
    {
        printf '# command\tversion\trecorded_at\n'
        for index in "${SEL_INDICES[@]}"; do
            command="${REQ_COMMANDS[$index]}"
            if have "$command"; then
                version="$(command_version "$command" | head -n1)"
                printf '%s\t%s\t%s\n' "$command" "${version:-present}" "$(date -u +%Y-%m-%dT%H:%M:%SZ)"
            fi
        done
    } >"$tmp"
    chmod 0644 "$tmp"
    mv -f -- "$tmp" "$STATE_FILE"
}

report_auth() {
    info "Authentication"
    if have gh; then
        if gh auth status >/dev/null 2>&1; then
            ok "GitHub CLI is authenticated"
        else
            info "GitHub CLI is not authenticated; run --auth gh when needed"
        fi
    else
        warn "gh is not installed; GitHub auth skipped"
    fi
    if have az; then
        if az account show >/dev/null 2>&1; then
            ok "Azure CLI is authenticated"
        else
            info "Azure CLI is not authenticated; run --auth az when needed"
        fi
    else
        warn "az is not installed; Azure auth skipped"
    fi
    if have opencode; then
        if opencode auth list >/dev/null 2>&1; then
            ok "OpenCode auth is configured"
        else
            info "OpenCode auth is not configured; run --auth opencode when needed"
        fi
    else
        warn "opencode is not installed; OpenCode auth skipped"
    fi
}

run_auth() {
    local target="$1"
    case "$target" in
    gh) have gh || fail "gh is not installed." ;;
    az) have az || fail "az is not installed." ;;
    opencode) have opencode || fail "opencode is not installed." ;;
    *) die "Unknown auth target: $target" ;;
    esac
    [[ -t 0 ]] || fail "--auth requires an interactive terminal."

    case "$target" in
    gh) gh auth login ;;
    az) az login ;;
    opencode) opencode auth login ;;
    esac
}

auth_mode() {
    local targets=() target
    case "$AUTH_MODE" in
    all) targets=(gh az opencode) ;;
    *) targets=("$AUTH_MODE") ;;
    esac
    for target in "${targets[@]}"; do
        case "$target" in
        gh)
            if have gh && gh auth status >/dev/null 2>&1; then
                ok "GitHub CLI is already authenticated"
                continue
            fi
            ;;
        az)
            if have az && az account show >/dev/null 2>&1; then
                ok "Azure CLI is already authenticated"
                continue
            fi
            ;;
        opencode)
            if have opencode && opencode auth list >/dev/null 2>&1; then
                ok "OpenCode auth is already configured"
                continue
            fi
            ;;
        esac
        run_auth "$target"
    done
}

dnf_packages_for_selection() {
    local index spec
    local -A seen=()
    for index in "${SEL_INDICES[@]}"; do
        [[ "${REQ_SOURCES[$index]}" == "dnf" ]] || continue
        spec="${REQ_SPECS[$index]}"
        if [[ -z "${seen[$spec]:-}" ]]; then
            seen["$spec"]=1
            printf '%s\n' "$spec"
        fi
    done
}

install_dnf_packages() {
    local -a packages=()
    mapfile -t packages < <(dnf_packages_for_selection)
    ((${#packages[@]} > 0)) || return 0
    info "Installing Fedora packages: ${packages[*]}"
    if ((DRY_RUN)); then
        info "Would run: $SUDO dnf install -y --refresh ${packages[*]}"
        return 0
    fi
    run_sudo dnf install -y --refresh "${packages[@]}" || fail "dnf package installation failed."
    ok "Fedora packages are installed"
}

export_managed_path() {
    local go_bin="$1"
    export PATH="$REPO_ROOT/tools/scripts/stack:$REPO_ROOT/tools/scripts/repos:$REPO_ROOT/tools/scripts/files:$GO_INSTALL_ROOT/current/bin:$NODE_INSTALL_ROOT/current/bin:$HOME/.cargo/bin:$DOTNET_INSTALL_ROOT:$DOTNET_INSTALL_ROOT/tools:$OPENCODE_INSTALL_ROOT/bin:$HOME/.local/bin:$go_bin:$PATH"
}

run_configure() {
    info "Applying the OpenCode configuration"
    if ((DRY_RUN)); then
        info "Would run $CONFIGURE_CMD with no arguments"
        return 0
    fi
    "$CONFIGURE_CMD" || {
        err "OpenCode configuration failed; the installed environment was left intact."
        err "Re-run: $CONFIGURE_CMD"
        exit 1
    }
}

print_plan() {
    local index command group source spec
    info "Provisioning plan (${SELECTED_GROUPS[*]})"
    for index in "${SEL_INDICES[@]}"; do
        command="${REQ_COMMANDS[$index]}"
        group="${REQ_GROUPS[$index]}"
        source="${REQ_SOURCES[$index]}"
        spec="${REQ_SPECS[$index]}"
        printf '  %-20s %-12s %s:%s\n' "$command" "$group" "$source" "$spec"
    done
    if selected_command go; then
        RESOLVED_GO_VERSION="$(latest_go_version 2>/dev/null || true)"
        printf '  Go target:          %s\n' "${RESOLVED_GO_VERSION:-latest}"
    fi
    if selected_command node; then
        RESOLVED_NODE_VERSION="$(latest_node_lts 2>/dev/null || true)"
        printf '  Node.js target:     %s\n' "${RESOLVED_NODE_VERSION:-lts}"
    fi
    printf '  PATH block:         %s\n' "$RC_FILE"
    printf '  OpenCode config:    %s\n' "$CONFIGURE_CMD"
}

apply_all() {
    local go_bin

    check_platform
    resolve_groups
    select_requirements
    RC_FILE="$(resolve_rc_file)"
    GO_BIN="$(resolve_go_bin)"

    if ((DRY_RUN == 0)); then
        confirm "Apply the provisioning plan for ${SELECTED_GROUPS[*]}?"
        if ! rc_writable "$RC_FILE"; then
            fail "Cannot write the PATH startup file: $RC_FILE"
        fi
        if [[ -n "$(dnf_packages_for_selection)" ]] || selected_command code; then
            run "$SUDO" -v || fail "sudo authentication failed."
        fi
    fi

    if ((DRY_RUN)); then
        print_plan
        return 0
    fi

    install_dnf_packages
    install_opencode
    install_go
    install_go_tools
    install_node
    install_rust
    install_dotnet
    install_npm_clis
    install_code
    install_repo_go_clis

    go_bin="$(resolve_go_bin)"
    export_managed_path "$go_bin"
    write_versions_state
    write_path_block "$RC_FILE" "$go_bin"
    run_configure

    ok "Provisioning complete."
    printf '  groups: %s\n' "${SELECTED_GROUPS[*]}"
    printf '  state:  %s\n' "$STATE_DIR"
    printf '  PATH:   %s\n' "$RC_FILE"
    printf '  Next:   source %s (or open a new terminal)\n' "$RC_FILE"
}

check_all() {
    local go_bin

    check_platform
    resolve_groups
    select_requirements
    RC_FILE="$(resolve_rc_file)"
    go_bin="$(resolve_go_bin)"
    export_managed_path "$go_bin"

    if ! check_requirements; then
        CHECK_FAILURES=$((CHECK_FAILURES + 1))
    fi
    if ! check_path "$RC_FILE" "$go_bin"; then
        CHECK_FAILURES=$((CHECK_FAILURES + 1))
    fi
    report_auth || true

    if ((CHECK_FAILURES > 0)); then
        fail "$CHECK_FAILURES check area(s) failed."
    fi
    ok "Provisioning checks passed (${SELECTED_GROUPS[*]})."
}

main() {
    parse_args "$@"
    case "$MODE" in
    check) check_all ;;
    apply) apply_all ;;
    register)
        check_platform
        RC_FILE="$(resolve_rc_file)"
        GO_BIN="$(resolve_go_bin)"
        if ((DRY_RUN == 0)) && ! rc_writable "$RC_FILE"; then
            fail "Cannot write the PATH startup file: $RC_FILE"
        fi
        write_path_block "$RC_FILE" "$GO_BIN"
        ;;
    unregister)
        check_platform
        RC_FILE="$(resolve_rc_file)"
        remove_path_blocks "$RC_FILE"
        ;;
    auth) auth_mode ;;
    *) die "Unknown mode: $MODE" ;;
    esac
}
