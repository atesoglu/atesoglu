#!/usr/bin/env bash
# shellcheck source-path=SCRIPTDIR
# Replayable OpenCode configuration installer.
#
# This script owns config, agents, commands, skills, AGENTS.md, and the MCP
# entry. It never installs packages, edits PATH or shell startup files, or
# touches auth data, sessions, logs, service.json, or the database.

set -Eeuo pipefail
IFS=$'\n\t'

SCRIPT_DIR="$(cd -- "$(dirname -- "$(readlink -f -- "${BASH_SOURCE[0]}")")" && pwd)"
PAYLOAD_DIR="$SCRIPT_DIR/payload"
TEMPLATE="$PAYLOAD_DIR/opencode.jsonc.tmpl"
MODELS_FILE="${ATESOGLU_OPENCODE_MODELS:-$SCRIPT_DIR/models.env}"
PROVISION_DIR="$(cd -- "$SCRIPT_DIR/../provision" && pwd -P)"
REQUIREMENTS_FILE="$PROVISION_DIR/requirements.tsv"
PERMISSIONS_CHECK="$SCRIPT_DIR/lib/assert-permissions.jq"
POLICIES_CHECK="$SCRIPT_DIR/lib/assert-policies.jq"

# shellcheck source=lib/common.sh
source "$SCRIPT_DIR/lib/common.sh"
# shellcheck source=lib/models.sh
source "$SCRIPT_DIR/lib/models.sh"
# shellcheck source=../provision/lib/requirements.sh
source "$PROVISION_DIR/lib/requirements.sh"

MODE="apply"
YES=0
FORCE=0
LINK=0
STRICT=0
DRY_RUN=0

PROFILE_OVERRIDE=""
PROFILE_NAME=""
RECORDED_PROFILE=""
RECORDED_PROFILE_INVALID=0
PROFILE_FILE=""
PROVIDER_POLICY_RULES=""

CONFIG_DIR=""
STATE_DIR=""
MANIFEST_FILE=""
BACKUP_STAMP=""
BACKUP_DIR=""
RENDERED_FILE=""
CHECK_FAILURES=0

ENTRY_RELS=()
ENTRY_KINDS=()
ENTRY_SRCS=()
ENTRY_HASHES=()
ENTRY_SOURCES=()

declare -A MANIFEST_HASH=()
declare -A MANIFEST_SOURCE=()
declare -A MANIFEST_MODE=()
declare -A MANIFEST_TARGET=()
MANIFEST_PATHS=()

declare -A PLAN_ACTION=()
declare -A PLAN_MODE=()
declare -A PLAN_TARGET=()
declare -A PLAN_HASH=()
declare -A PLAN_SOURCE=()
declare -A PLAN_STALE=()
PLAN_REMOVE_JSON=0
PLAN_CHANGES=0

declare -A NEW_REL_SET=()
declare -A NEW_HASH=()
declare -A NEW_SOURCE=()
declare -A NEW_MODE=()
declare -A NEW_TARGET=()
NEW_REL_ORDER=()

usage() {
    cat <<'EOF'
Usage: tools/opencode/configure.sh [OPTION]

Apply the managed OpenCode configuration, or inspect it without writing.

  (no option)   Apply configuration
  --check       Compare desired vs installed; no writes. Exit 1 on drift.
  --dry-run     Print actions only; no target writes.
  --doctor      Report environment, dependencies, models, permissions, MCP.
  --force       Overwrite unmanaged/foreign files after backing them up.
  --link        Symlink static payload files instead of copying them.
  --profile NAME
                Select the model profile (free-tier or claude). Defaults to
                OPENCODE_PROFILE, then the recorded profile, then free-tier.
  --uninstall   Remove only unchanged managed files.
  --yes         Non-interactive; skip the apply and paid-profile confirmations.
  --strict      Treat warnings as failures (useful with --check/--doctor).
  --help        Show this help.

Exit codes: 0 success, 1 drift/validation failure, 2 script or usage error.
EOF
}

parse_args() {
    local mode_set=0
    while (($# > 0)); do
        case "$1" in
            --check)
                ((mode_set == 0)) || die "Choose one of --check, --doctor, or --uninstall."
                MODE="check"
                mode_set=1
                ;;
            --doctor)
                ((mode_set == 0)) || die "Choose one of --check, --doctor, or --uninstall."
                MODE="doctor"
                mode_set=1
                ;;
            --uninstall)
                ((mode_set == 0)) || die "Choose one of --check, --doctor, or --uninstall."
                MODE="uninstall"
                mode_set=1
                ;;
            --dry-run) DRY_RUN=1 ;;
            --force) FORCE=1 ;;
            --link) LINK=1 ;;
            --profile)
                (($# >= 2)) || die "--profile requires a value."
                PROFILE_OVERRIDE="$2"
                is_valid_profile_name "$PROFILE_OVERRIDE" \
                    || die "Invalid profile name: $PROFILE_OVERRIDE"
                shift
                ;;
            --yes) YES=1 ;;
            --strict) STRICT=1 ;;
            --help | -h)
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

    if [[ "$MODE" == "check" || "$MODE" == "doctor" ]]; then
        ((FORCE == 0)) || die "--force is only valid when applying or uninstalling."
    fi
    if [[ "$MODE" == "doctor" && "$LINK" == "1" ]]; then
        die "--link is not valid with --doctor."
    fi
    if [[ "$MODE" == "uninstall" && -n "$PROFILE_OVERRIDE" ]]; then
        die "--profile is not valid with --uninstall; uninstall removes the recorded profile."
    fi
}

read_recorded_profile() {
    local recorded=""
    RECORDED_PROFILE=""
    RECORDED_PROFILE_INVALID=0
    [[ -f "$PROFILE_FILE" ]] || return 0
    IFS= read -r recorded <"$PROFILE_FILE" || true
    recorded="${recorded%$'\r'}"
    if [[ -z "$recorded" ]] || ! is_valid_profile_name "$recorded"; then
        RECORDED_PROFILE_INVALID=1
        return 0
    fi
    RECORDED_PROFILE="$recorded"
}

resolve_profile_selection() {
    local env_profile="${OPENCODE_PROFILE:-}"

    read_recorded_profile
    if [[ -n "$PROFILE_OVERRIDE" ]]; then
        if ((RECORDED_PROFILE_INVALID)); then
            warn "Ignoring an empty or invalid recorded profile in $PROFILE_FILE."
        fi
        PROFILE_NAME="$PROFILE_OVERRIDE"
    elif [[ -n "$env_profile" ]]; then
        is_valid_profile_name "$env_profile" || fail "Invalid OPENCODE_PROFILE: $env_profile"
        if ((RECORDED_PROFILE_INVALID)); then
            warn "Ignoring an empty or invalid recorded profile in $PROFILE_FILE."
        fi
        PROFILE_NAME="$env_profile"
    else
        if ((RECORDED_PROFILE_INVALID)); then
            warn "Recorded profile is empty or invalid in $PROFILE_FILE; using the models.env default."
        fi
        PROFILE_NAME="$RECORDED_PROFILE"
    fi
}

load_profile_models() {
    local requested="$PROFILE_NAME"

    if [[ -n "$PROFILE_NAME" ]]; then
        OPENCODE_PROFILE="$PROFILE_NAME"
    else
        unset OPENCODE_PROFILE
    fi
    load_models_file "$MODELS_FILE"
    if [[ -n "$requested" && "$PROFILE" != "$requested" ]]; then
        fail "models.env selected profile '$PROFILE' but '$requested' was requested."
    fi
    PROFILE_NAME="$PROFILE"
    is_valid_profile_name "$PROFILE_NAME" || fail "Invalid profile selected by $MODELS_FILE: $PROFILE_NAME"
}

write_profile_state() {
    local current=""
    local tmp

    [[ -n "$PROFILE" ]] || die "No profile selected."
    ensure_dir "$STATE_DIR"
    if [[ -f "$PROFILE_FILE" ]]; then
        IFS= read -r current <"$PROFILE_FILE" || true
        current="${current%$'\r'}"
        [[ "$current" == "$PROFILE" ]] && return 0
    fi
    tmp="$(mktemp "$STATE_DIR/.profile.XXXXXX")"
    printf '%s\n' "$PROFILE" >"$tmp"
    chmod 0644 "$tmp"
    mv -f -- "$tmp" "$PROFILE_FILE"
}

check_profile_state() {
    if ((RECORDED_PROFILE_INVALID)); then
        report_drift "profile" "recorded profile is empty or invalid; expected $PROFILE"
        return 0
    fi
    if [[ -z "$RECORDED_PROFILE" ]]; then
        if [[ "$PROFILE" != "$DEFAULT_PROFILE" ]]; then
            report_drift "profile" "no recorded profile; expected $PROFILE"
        fi
        return 0
    fi
    if [[ "$RECORDED_PROFILE" != "$PROFILE" ]]; then
        report_drift "profile" "recorded $RECORDED_PROFILE; expected $PROFILE"
    fi
}

confirm_paid_switch() {
    local answer

    [[ "$ALLOW_PAID" == "yes" ]] || return 0
    [[ "$PROFILE" != "${RECORDED_PROFILE:-}" ]] || return 0
    ((YES == 0)) || return 0
    if [[ ! -t 0 ]]; then
        fail "Profile $PROFILE allows paid providers; re-run with --yes to confirm in a non-interactive shell."
    fi
    printf '%sProfile %s allows paid providers. Switch to it? [y/N] %s\n' \
        "$C_BOLD" "$PROFILE" "$C_RESET"
    if ! read -r answer; then
        fail "Aborted; no answer."
    fi
    case "$answer" in
        y | Y | yes | YES | Yes) return 0 ;;
        *) fail "Aborted; no files changed." ;;
    esac
}

managed_entries() {
    local file
    printf 'opencode.jsonc\trendered\t%s\n' "$TEMPLATE"
    printf 'AGENTS.md\tcopy\t%s\n' "$PAYLOAD_DIR/AGENTS.md"

    for file in "$PAYLOAD_DIR"/agents/*.md; do
        [[ -e "$file" ]] || continue
        printf 'agents/%s\tcopy\t%s\n' "$(basename -- "$file")" "$file"
    done
    for file in "$PAYLOAD_DIR"/commands/*.md; do
        [[ -e "$file" ]] || continue
        printf 'commands/%s\tcopy\t%s\n' "$(basename -- "$file")" "$file"
    done
    for file in "$PAYLOAD_DIR"/skills/*/SKILL.md; do
        [[ -e "$file" ]] || continue
        printf 'skills/%s/SKILL.md\tcopy\t%s\n' "$(basename -- "$(dirname -- "$file")")" "$file"
    done
}

render_template() {
    local source="$1"
    local destination="$2"
    local content

    [[ -r "$source" ]] || fail "Template not found: $source"
    content="$(<"$source")"
    content="${content//@@PROVIDER_POLICY_RULES@@/$PROVIDER_POLICY_RULES}"
    content="${content//@@MODEL_ROOT@@/$MODEL_ROOT}"
    content="${content//@@MODEL_BUILD@@/$MODEL_BUILD}"
    content="${content//@@MODEL_FAST@@/$MODEL_FAST}"
    content="${content//@@MODEL_ORCHESTRATOR@@/$MODEL_ORCHESTRATOR}"
    content="${content//@@MODEL_ARCHITECT@@/$MODEL_ARCHITECT}"
    content="${content//@@MODEL_IMPLEMENTER@@/$MODEL_IMPLEMENTER}"
    content="${content//@@MODEL_TESTER@@/$MODEL_TESTER}"
    content="${content//@@MODEL_REVIEWER@@/$MODEL_REVIEWER}"

    ensure_dir "$(dirname -- "$destination")"
    printf '%s\n' "$content" >"$destination"

    if grep -qE '@@[A-Z0-9_]+@@' "$destination"; then
        fail "Unrendered placeholder remains in $destination"
    fi
}

render_payload() {
    make_temp_dir "atesoglu-opencode-render"
    PROVIDER_POLICY_RULES="$(render_provider_policy_rules)"
    RENDERED_FILE="$TEMP_DIR/opencode.jsonc"
    render_template "$TEMPLATE" "$RENDERED_FILE"
}

collect_entries() {
    local rel kind source hash source_rel
    local -A seen=()

    ENTRY_RELS=()
    ENTRY_KINDS=()
    ENTRY_SRCS=()
    ENTRY_HASHES=()
    ENTRY_SOURCES=()

    while IFS=$'\t' read -r rel kind source; do
        [[ -n "$rel" ]] || continue
        is_safe_relative_path "$rel" || die "Unsafe managed path: $rel"
        [[ -z "${seen[$rel]:-}" ]] || die "Duplicate managed path: $rel"
        seen["$rel"]=1
        [[ -e "$source" ]] || die "Payload source missing: $source"
        case "$kind" in
            rendered) hash="$(sha256_file "$RENDERED_FILE")" ;;
            copy) hash="$(sha256_file "$source")" ;;
            *) die "Unknown entry kind: $kind" ;;
        esac
        source_rel="${source#"$SCRIPT_DIR"/}"
        ENTRY_RELS+=("$rel")
        ENTRY_KINDS+=("$kind")
        ENTRY_SRCS+=("$source")
        ENTRY_HASHES+=("$hash")
        ENTRY_SOURCES+=("$source_rel")
    done < <(managed_entries | LC_ALL=C sort)

    ((${#ENTRY_RELS[@]} > 0)) || die "Payload contains no managed files."
}

entry_desired_mode() {
    local index="$1"
    if [[ "${ENTRY_KINDS[$index]}" == "rendered" ]]; then
        printf 'copy\n'
    elif ((LINK)); then
        printf 'symlink\n'
    else
        printf 'copy\n'
    fi
}

check_expected_mode() {
    local index="$1"
    local rel="${ENTRY_RELS[$index]}"
    local kind="${ENTRY_KINDS[$index]}"
    if [[ "$kind" == "rendered" ]]; then
        printf 'copy\n'
        return 0
    fi
    if ((LINK)); then
        printf 'symlink\n'
        return 0
    fi
    if [[ -n "${MANIFEST_MODE[$rel]:-}" ]]; then
        printf '%s\n' "${MANIFEST_MODE[$rel]}"
        return 0
    fi
    printf 'copy\n'
}

read_manifest() {
    local path hash source mode target
    MANIFEST_HASH=()
    MANIFEST_SOURCE=()
    MANIFEST_MODE=()
    MANIFEST_TARGET=()
    MANIFEST_PATHS=()

    [[ -f "$MANIFEST_FILE" ]] || return 0

    while IFS=$'\t' read -r path hash source mode target; do
        [[ -z "$path" || "$path" == \#* ]] && continue
        is_safe_relative_path "$path" || fail "Manifest contains an unsafe path: $path"
        [[ "$hash" =~ ^[0-9a-f]{64}$ ]] || fail "Manifest contains an invalid hash for $path"
        [[ -n "$source" ]] || fail "Manifest is missing a source for $path"
        if [[ -z "$mode" ]]; then
            mode="copy"
        fi
        case "$mode" in
            copy) target="" ;;
            symlink) [[ -n "$target" ]] || fail "Manifest is missing a link target for $path" ;;
            *) fail "Manifest contains an invalid mode for $path: $mode" ;;
        esac
        [[ -z "${MANIFEST_MODE[$path]:-}" ]] || fail "Manifest contains a duplicate path: $path"
        MANIFEST_PATHS+=("$path")
        MANIFEST_HASH["$path"]="$hash"
        MANIFEST_SOURCE["$path"]="$source"
        MANIFEST_MODE["$path"]="$mode"
        MANIFEST_TARGET["$path"]="$target"
    done <"$MANIFEST_FILE"
}

write_manifest() {
    local rel tmp
    local -a sorted=()

    ensure_dir "$STATE_DIR"
    tmp="$(mktemp "$STATE_DIR/.manifest.XXXXXX")"

    {
        printf '# Managed by tools/opencode/configure.sh. Do not edit by hand.\n'
        printf '# path\tsha256\tsource\tmode\ttarget\n'
        if ((${#NEW_REL_ORDER[@]} > 0)); then
            mapfile -t sorted < <(printf '%s\n' "${NEW_REL_ORDER[@]}" | LC_ALL=C sort)
            for rel in "${sorted[@]}"; do
                printf '%s\t%s\t%s\t%s\t%s\n' \
                    "$rel" \
                    "${NEW_HASH[$rel]}" \
                    "${NEW_SOURCE[$rel]}" \
                    "${NEW_MODE[$rel]}" \
                    "${NEW_TARGET[$rel]}"
            done
        fi
    } >"$tmp"

    if [[ -f "$MANIFEST_FILE" ]] && cmp -s "$tmp" "$MANIFEST_FILE"; then
        rm -f -- "$tmp"
        return 0
    fi

    chmod 0644 "$tmp"
    mv -f -- "$tmp" "$MANIFEST_FILE"
}

record_new_manifest() {
    local rel="$1"
    local hash="$2"
    local source="$3"
    local mode="$4"
    local target="$5"

    if [[ -z "${NEW_REL_SET[$rel]:-}" ]]; then
        NEW_REL_SET["$rel"]=1
        NEW_REL_ORDER+=("$rel")
    fi
    NEW_HASH["$rel"]="$hash"
    NEW_SOURCE["$rel"]="$source"
    NEW_MODE["$rel"]="$mode"
    NEW_TARGET["$rel"]="$target"
}

reset_new_manifest() {
    NEW_REL_SET=()
    NEW_HASH=()
    NEW_SOURCE=()
    NEW_MODE=()
    NEW_TARGET=()
    NEW_REL_ORDER=()
}

validate_stage() {
    local stage stage_config agents_json agents_err config_json config_err id
    make_temp_dir "atesoglu-opencode-stage"
    stage="$TEMP_DIR"
    stage_config="$stage/config"
    agents_json="$stage/agents.json"
    agents_err="$stage/agents.err"
    config_json="$stage/config.json"
    config_err="$stage/config.err"

    ensure_dir "$stage/home/.config"
    ensure_dir "$stage/data"
    ensure_dir "$stage/cache"
    ensure_dir "$stage/state"
    ensure_dir "$stage/tmp"
    ensure_dir "$stage_config/agents"
    ensure_dir "$stage_config/commands"
    ensure_dir "$stage_config/skills"

    render_template "$TEMPLATE" "$stage_config/opencode.jsonc"
    cp -a -- "$PAYLOAD_DIR/AGENTS.md" "$stage_config/AGENTS.md"
    cp -a -- "$PAYLOAD_DIR"/agents/. "$stage_config/agents/"
    cp -a -- "$PAYLOAD_DIR"/commands/. "$stage_config/commands/"
    if [[ -d "$PAYLOAD_DIR/skills" ]]; then
        cp -a -- "$PAYLOAD_DIR"/skills/. "$stage_config/skills/"
    fi

    if ! env -u OPENCODE_CONFIG -u OPENCODE_CONFIG_CONTENT \
        HOME="$stage/home" \
        XDG_CONFIG_HOME="$stage/home/.config" \
        XDG_DATA_HOME="$stage/data" \
        XDG_CACHE_HOME="$stage/cache" \
        XDG_STATE_HOME="$stage/state" \
        TMPDIR="$stage/tmp" \
        OPENCODE_CONFIG_DIR="$stage_config" \
        OPENCODE_DISABLE_PROJECT_CONFIG=1 \
        NO_COLOR=1 \
        opencode debug agents --standalone >"$agents_json" 2>"$agents_err"; then
        cat "$agents_err" >&2
        fail "Staged OpenCode configuration failed to load."
    fi

    for id in orchestrator architect implementer tester reviewer compaction title summary; do
        if ! jq -e --arg id "$id" 'any(.[]; .id == $id)' "$agents_json" >/dev/null; then
            fail "Staged configuration did not load agent: $id"
        fi
    done

    assert_agent_models "$agents_json"
    assert_effective_permissions "$agents_json"

    if ! env -u OPENCODE_CONFIG -u OPENCODE_CONFIG_CONTENT \
        HOME="$stage/home" \
        XDG_CONFIG_HOME="$stage/home/.config" \
        XDG_DATA_HOME="$stage/data" \
        XDG_CACHE_HOME="$stage/cache" \
        XDG_STATE_HOME="$stage/state" \
        TMPDIR="$stage/tmp" \
        OPENCODE_CONFIG_DIR="$stage_config" \
        OPENCODE_DISABLE_PROJECT_CONFIG=1 \
        NO_COLOR=1 \
        opencode debug config --standalone >"$config_json" 2>"$config_err"; then
        cat "$config_err" >&2
        fail "Staged OpenCode configuration sources failed to load."
    fi
    if ! jq -e '.. | objects | select(.mcp.servers.context7? != null)' "$config_json" >/dev/null; then
        fail "Staged configuration is missing the Context7 MCP entry."
    fi
    assert_effective_policies "$config_json"
}

assert_effective_permissions() {
    local agents_json="$1"
    local failures

    if ! failures="$(jq -c -f "$PERMISSIONS_CHECK" "$agents_json" 2>/dev/null)"; then
        fail "Could not evaluate effective permissions from $agents_json"
    fi
    if [[ "$failures" != "[]" ]]; then
        jq -r '.[]' <<<"$failures" >&2
        fail "Effective permission assertions failed."
    fi
}

assert_effective_policies() {
    local config_json="$1"
    local failures

    if ! failures="$(jq -c --arg allowed "$ALLOWED_PROVIDERS" -f "$POLICIES_CHECK" "$config_json" 2>/dev/null)"; then
        fail "Could not evaluate provider policies from $config_json"
    fi
    if [[ "$failures" != "[]" ]]; then
        jq -r '.[]' <<<"$failures" >&2
        fail "Effective provider policy assertions failed."
    fi
}

report_drift() {
    local path="$1"
    local message="$2"
    printf '%sdrift%s %s: %s\n' "$C_RED" "$C_RESET" "$path" "$message" >&2
    CHECK_FAILURES=$((CHECK_FAILURES + 1))
}

do_check() {
    local index rel dest mode target expected_hash actual_hash
    CHECK_FAILURES=0

    check_profile_state

    for index in "${!ENTRY_RELS[@]}"; do
        rel="${ENTRY_RELS[$index]}"
        dest="$CONFIG_DIR/$rel"
        mode="$(check_expected_mode "$index")"
        target=""
        [[ "$mode" == "symlink" ]] && target="${ENTRY_SRCS[$index]}"
        expected_hash="${ENTRY_HASHES[$index]}"

        if [[ ! -e "$dest" && ! -L "$dest" ]]; then
            report_drift "$rel" "missing"
            continue
        fi
        if [[ -z "${MANIFEST_MODE[$rel]:-}" ]]; then
            report_drift "$rel" "exists but is not managed by the manifest"
            continue
        fi
        if [[ "${MANIFEST_MODE[$rel]}" != "$mode" ]]; then
            report_drift "$rel" "mode is ${MANIFEST_MODE[$rel]}, expected $mode"
        fi
        if [[ "${MANIFEST_HASH[$rel]}" != "$expected_hash" ]]; then
            report_drift "$rel" "payload or manifest hash changed; re-run configure.sh"
        fi

        if [[ "$mode" == "symlink" ]]; then
            if [[ ! -L "$dest" ]]; then
                report_drift "$rel" "expected a symlink, found a regular file"
                continue
            fi
            if [[ "$(readlink -- "$dest")" != "$target" ]]; then
                report_drift "$rel" "symlink points to $(readlink -- "$dest"), expected $target"
                continue
            fi
            if [[ ! -e "$target" ]]; then
                report_drift "$rel" "symlink target is missing: $target"
                continue
            fi
            actual_hash="$(sha256_file "$target")"
        else
            if [[ -L "$dest" ]]; then
                report_drift "$rel" "expected a regular file, found a symlink"
                continue
            fi
            actual_hash="$(sha256_file "$dest")"
        fi
        if [[ "$actual_hash" != "$expected_hash" ]]; then
            report_drift "$rel" "content differs from the payload"
        fi
    done

    for rel in "${MANIFEST_PATHS[@]}"; do
        if ! grep -Fxq -- "$rel" < <(printf '%s\n' "${ENTRY_RELS[@]}"); then
            report_drift "$rel" "stale managed file; re-run configure.sh to remove it"
        fi
    done

    if [[ -e "$CONFIG_DIR/opencode.json" || -L "$CONFIG_DIR/opencode.json" ]]; then
        report_drift "opencode.json" "foreign config file conflicts with managed opencode.jsonc"
    fi

    if ((CHECK_FAILURES > 0)); then
        fail "$CHECK_FAILURES drift item(s) found."
    fi
    strict_warnings
    ok "OpenCode configuration is in sync."
}

plan_apply() {
    local index rel dest mode target hash manifest_known stale_mode stale_target
    local action

    PLAN_ACTION=()
    PLAN_MODE=()
    PLAN_TARGET=()
    PLAN_HASH=()
    PLAN_SOURCE=()
    PLAN_STALE=()
    PLAN_REMOVE_JSON=0
    PLAN_CHANGES=0

    if [[ -e "$CONFIG_DIR/opencode.json" || -L "$CONFIG_DIR/opencode.json" ]]; then
        if ((FORCE == 0)); then
            fail "Foreign $CONFIG_DIR/opencode.json conflicts with the managed opencode.jsonc. Re-run with --force to back it up and remove it."
        fi
        PLAN_REMOVE_JSON=1
        PLAN_CHANGES=$((PLAN_CHANGES + 1))
    fi

    for index in "${!ENTRY_RELS[@]}"; do
        rel="${ENTRY_RELS[$index]}"
        dest="$CONFIG_DIR/$rel"
        mode="$(entry_desired_mode "$index")"
        target=""
        [[ "$mode" == "symlink" ]] && target="${ENTRY_SRCS[$index]}"
        hash="${ENTRY_HASHES[$index]}"
        manifest_known="${MANIFEST_MODE[$rel]:-}"
        action=""

        if [[ -d "$dest" ]]; then
            fail "Refusing to replace a directory with a managed file: $dest"
        fi

        if [[ ! -e "$dest" && ! -L "$dest" ]]; then
            action="install"
        elif [[ -z "$manifest_known" ]]; then
            if ((FORCE == 0)); then
                fail "Refusing to overwrite unmanaged file $dest. Re-run with --force to back it up."
            fi
            action="install"
        elif [[ "$mode" == "symlink" ]]; then
            if [[ -L "$dest" && "$(readlink -- "$dest")" == "$target" ]]; then
                if [[ "${MANIFEST_HASH[$rel]}" != "$hash" ]]; then
                    action="refresh"
                else
                    action="skip"
                fi
            else
                action="install"
            fi
        else
            if [[ ! -L "$dest" && -f "$dest" && "$(sha256_file "$dest")" == "$hash" ]]; then
                if [[ "${MANIFEST_HASH[$rel]}" != "$hash" || "${MANIFEST_MODE[$rel]}" != "copy" ]]; then
                    action="refresh"
                else
                    action="skip"
                fi
            else
                action="install"
            fi
        fi

        PLAN_ACTION["$rel"]="$action"
        PLAN_MODE["$rel"]="$mode"
        PLAN_TARGET["$rel"]="$target"
        PLAN_HASH["$rel"]="$hash"
        PLAN_SOURCE["$rel"]="${ENTRY_SOURCES[$index]}"
        if [[ "$action" != "skip" ]]; then
            PLAN_CHANGES=$((PLAN_CHANGES + 1))
        fi
    done

    for rel in "${MANIFEST_PATHS[@]}"; do
        if grep -Fxq -- "$rel" < <(printf '%s\n' "${ENTRY_RELS[@]}"); then
            continue
        fi
        dest="$CONFIG_DIR/$rel"
        stale_mode="${MANIFEST_MODE[$rel]}"
        stale_target="${MANIFEST_TARGET[$rel]}"

        if [[ ! -e "$dest" && ! -L "$dest" ]]; then
            PLAN_STALE["$rel"]="drop"
            PLAN_CHANGES=$((PLAN_CHANGES + 1))
        elif [[ "$stale_mode" == "symlink" ]]; then
            if [[ -L "$dest" && "$(readlink -- "$dest")" == "$stale_target" ]]; then
                PLAN_STALE["$rel"]="remove"
                PLAN_CHANGES=$((PLAN_CHANGES + 1))
            elif ((FORCE)); then
                PLAN_STALE["$rel"]="force-remove"
                PLAN_CHANGES=$((PLAN_CHANGES + 1))
            else
                PLAN_STALE["$rel"]="skip"
            fi
        elif [[ ! -L "$dest" && -f "$dest" && "$(sha256_file "$dest")" == "${MANIFEST_HASH[$rel]}" ]]; then
            PLAN_STALE["$rel"]="remove"
            PLAN_CHANGES=$((PLAN_CHANGES + 1))
        elif ((FORCE)); then
            PLAN_STALE["$rel"]="force-remove"
            PLAN_CHANGES=$((PLAN_CHANGES + 1))
        else
            PLAN_STALE["$rel"]="skip"
        fi
    done
}

print_dry_run() {
    local index rel action
    info "Dry run; no files will be changed."
    printf '  profile: %s (paid: %s)\n' "$PROFILE" "$ALLOW_PAID"
    if [[ "$RECORDED_PROFILE" != "$PROFILE" ]]; then
        printf '  would record profile %s\n' "$PROFILE"
    fi

    if ((PLAN_REMOVE_JSON)); then
        printf '  would back up and remove foreign %s/opencode.json\n' "$CONFIG_DIR"
    fi
    for index in "${!ENTRY_RELS[@]}"; do
        rel="${ENTRY_RELS[$index]}"
        action="${PLAN_ACTION[$rel]}"
        case "$action" in
            install) printf '  would install %s (%s)\n' "$rel" "${PLAN_MODE[$rel]}" ;;
            refresh) printf '  would refresh manifest entry for %s\n' "$rel" ;;
            skip) ;;
        esac
    done
    for rel in "${!PLAN_STALE[@]}"; do
        case "${PLAN_STALE[$rel]}" in
            remove | force-remove) printf '  would remove stale %s\n' "$rel" ;;
            drop) printf '  would drop stale manifest entry for %s\n' "$rel" ;;
            skip) printf '  would keep modified stale file %s\n' "$rel" ;;
        esac
    done
}

apply_plan() {
    local index rel dest mode target source action content changed=0 refreshed=0 removed=0 kept=0
    local stale_mode stale_target

    if ((DRY_RUN)); then
        print_dry_run
        return 0
    fi

    if ((PLAN_CHANGES == 0)); then
        strict_warnings
        confirm_paid_switch
        info "No changes; configuration is already in sync (profile: $PROFILE)."
        return 0
    fi

    strict_warnings
    confirm_paid_switch
    confirm_apply

    ensure_dir "$CONFIG_DIR"
    reset_new_manifest

    if ((PLAN_REMOVE_JSON)); then
        backup_file "$CONFIG_DIR/opencode.json" "opencode.json" "$BACKUP_STAMP"
        rm -f -- "$CONFIG_DIR/opencode.json"
        removed=$((removed + 1))
    fi

    for index in "${!ENTRY_RELS[@]}"; do
        rel="${ENTRY_RELS[$index]}"
        dest="$CONFIG_DIR/$rel"
        mode="${PLAN_MODE[$rel]}"
        target="${PLAN_TARGET[$rel]}"
        source="${PLAN_SOURCE[$rel]}"
        action="${PLAN_ACTION[$rel]}"

        case "$action" in
            install)
                [[ -e "$dest" || -L "$dest" ]] && backup_file "$dest" "$rel" "$BACKUP_STAMP"
                if [[ "$mode" == "symlink" ]]; then
                    symlink_atomic "$target" "$dest"
                else
                    if [[ "${ENTRY_KINDS[$index]}" == "rendered" ]]; then
                        content="$RENDERED_FILE"
                    else
                        content="${ENTRY_SRCS[$index]}"
                    fi
                    copy_atomic "$content" "$dest" 0644
                fi
                changed=$((changed + 1))
                ;;
            refresh)
                refreshed=$((refreshed + 1))
                ;;
            skip) ;;
            *) die "Unknown apply action for $rel: $action" ;;
        esac

        record_new_manifest "$rel" "${PLAN_HASH[$rel]}" "$source" "$mode" "$target"
    done

    for rel in "${!PLAN_STALE[@]}"; do
        dest="$CONFIG_DIR/$rel"
        action="${PLAN_STALE[$rel]}"
        stale_mode="${MANIFEST_MODE[$rel]}"
        stale_target="${MANIFEST_TARGET[$rel]}"
        case "$action" in
            remove)
                rm -f -- "$dest"
                removed=$((removed + 1))
                ;;
            force-remove)
                [[ -e "$dest" || -L "$dest" ]] && backup_file "$dest" "$rel" "$BACKUP_STAMP"
                rm -f -- "$dest"
                removed=$((removed + 1))
                ;;
            drop)
                removed=$((removed + 1))
                ;;
            skip)
                warn "Keeping modified stale file: $dest"
                record_new_manifest "$rel" "${MANIFEST_HASH[$rel]}" "${MANIFEST_SOURCE[$rel]}" "$stale_mode" "$stale_target"
                kept=$((kept + 1))
                ;;
            *) die "Unknown stale action for $rel: $action" ;;
        esac
    done

    write_manifest
    ok "Applied OpenCode configuration."
    printf '  installed/updated: %d\n' "$changed"
    printf '  manifest refreshed: %d\n' "$refreshed"
    printf '  removed: %d\n' "$removed"
    printf '  kept modified: %d\n' "$kept"
    printf '  profile: %s\n' "$PROFILE"
    printf '  state: %s\n' "$STATE_DIR"
    if [[ -d "$BACKUP_DIR" ]]; then
        printf '  backup: %s\n' "$BACKUP_DIR"
    fi
    printf 'Config changes apply live. If a new agent, command, or skill is not listed, reload from the command palette (Ctrl+P) or restart the TUI.\n'
}

confirm_uninstall() {
    local answer
    if ((YES || DRY_RUN)); then
        return 0
    fi
    if [[ ! -t 0 ]]; then
        fail "Refusing to uninstall without --yes in a non-interactive shell."
    fi
    printf '%sRemove the managed OpenCode files from %s? [y/N] %s' "$C_BOLD" "$CONFIG_DIR" "$C_RESET"
    read -r answer
    case "$answer" in
        y | Y | yes | YES | Yes) return 0 ;;
        *) fail "Aborted; no files changed." ;;
    esac
}

do_uninstall() {
    local rel dest mode target action
    local removed=0 kept=0 missing=0
    local -A remain=()

    check_platform
    CONFIG_DIR="$(resolve_config_dir)"
    STATE_DIR="$(resolve_state_dir)"
    MANIFEST_FILE="$STATE_DIR/manifest.tsv"
    PROFILE_FILE="$STATE_DIR/profile"
    BACKUP_STAMP="$(date -u +%Y%m%dT%H%M%SZ)-$$"
    BACKUP_DIR="$STATE_DIR/backups/$BACKUP_STAMP"

    read_manifest
    if ((${#MANIFEST_PATHS[@]} == 0)); then
        if ((DRY_RUN)); then
            if [[ -f "$PROFILE_FILE" ]]; then
                printf '  would remove profile state\n'
            fi
            info "No managed files to uninstall."
            return 0
        fi
        if [[ -f "$PROFILE_FILE" ]]; then
            rm -f -- "$PROFILE_FILE"
            info "Removed recorded profile state."
        fi
        info "No managed files to uninstall."
        return 0
    fi

    confirm_uninstall

    for rel in "${MANIFEST_PATHS[@]}"; do
        dest="$CONFIG_DIR/$rel"
        mode="${MANIFEST_MODE[$rel]}"
        target="${MANIFEST_TARGET[$rel]}"

        if [[ ! -e "$dest" && ! -L "$dest" ]]; then
            missing=$((missing + 1))
            continue
        fi

        if [[ -d "$dest" ]]; then
            warn "Skipping directory: $dest"
            remain["$rel"]=1
            kept=$((kept + 1))
            continue
        fi

        if [[ "$mode" == "symlink" ]]; then
            if [[ -L "$dest" && "$(readlink -- "$dest")" == "$target" ]]; then
                action="remove"
            elif ((FORCE)); then
                action="force-remove"
            else
                action="skip"
            fi
        else
            if [[ ! -L "$dest" && -f "$dest" && "$(sha256_file "$dest")" == "${MANIFEST_HASH[$rel]}" ]]; then
                action="remove"
            elif ((FORCE)); then
                action="force-remove"
            else
                action="skip"
            fi
        fi

        case "$action" in
            remove | force-remove)
                if ((DRY_RUN)); then
                    printf '  would remove %s\n' "$rel"
                else
                    if [[ "$action" == "force-remove" ]]; then
                        backup_file "$dest" "$rel" "$BACKUP_STAMP"
                    fi
                    rm -f -- "$dest"
                fi
                removed=$((removed + 1))
                ;;
            skip)
                warn "Skipping modified managed file: $dest"
                remain["$rel"]=1
                kept=$((kept + 1))
                ;;
        esac
    done

    if ((DRY_RUN)); then
        info "Dry run; no files were removed."
        return 0
    fi

    if ((${#remain[@]} > 0)); then
        reset_new_manifest
        for rel in "${!remain[@]}"; do
            record_new_manifest "$rel" "${MANIFEST_HASH[$rel]}" "${MANIFEST_SOURCE[$rel]}" "${MANIFEST_MODE[$rel]}" "${MANIFEST_TARGET[$rel]}"
        done
        write_manifest
    else
        rm -f -- "$MANIFEST_FILE" "$PROFILE_FILE"
    fi

    ok "Uninstalled managed OpenCode files."
    printf '  removed: %d\n' "$removed"
    printf '  already missing: %d\n' "$missing"
    printf '  kept modified: %d\n' "$kept"
    if ((kept > 0)); then
        printf '  restore or remove the kept files, then re-run --uninstall.\n'
    fi
}

doctor_online_models() {
    local api="$TEMP_DIR/models-dev.json"
    local spec model provider model_id cost_state variant_ok input output failed=0

    if ! have curl; then
        warn "curl is missing; online models.dev variant and cost checks were skipped."
        return 0
    fi
    if ! curl -fsSL --max-time 30 -o "$api" "https://models.dev/api.json"; then
        warn "models.dev is unavailable; online variant and cost checks were skipped."
        return 0
    fi
    if ! jq -e 'type == "object"' "$api" >/dev/null 2>&1; then
        warn "models.dev returned an unexpected payload; online checks were skipped."
        return 0
    fi

    while IFS= read -r spec; do
        [[ -n "$spec" ]] || continue
        parse_model_spec "$spec"
        provider="$P_MODEL_PROVIDER"
        model_id="$P_MODEL_ID"

        if ! jq -e --arg provider "$provider" 'has($provider)' "$api" >/dev/null 2>&1; then
            warn "$spec: provider '$provider' is not listed in models.dev; variant and cost checks skipped."
            continue
        fi
        model="$(jq -c --arg provider "$provider" --arg model "$model_id" \
            '.[$provider].models[$model] // empty' "$api")"
        if [[ -z "$model" ]]; then
            warn "$spec: model is not listed under provider '$provider' in models.dev; variant and cost checks skipped."
            continue
        fi

        if [[ -n "$P_MODEL_VARIANT" ]]; then
            variant_ok="$(jq -r --arg v "$P_MODEL_VARIANT" \
                '([.reasoning_options[]? | select(.type == "effort") | .values[]] | index($v)) != null' <<<"$model")"
            if [[ "$variant_ok" != "true" ]]; then
                warn "$spec: variant #$P_MODEL_VARIANT is not advertised by models.dev."
            fi
        fi

        cost_state="$(jq -r '
            if (.cost.input == null and .cost.output == null) then "unknown"
            elif ((.cost.input // 0) == 0 and (.cost.output // 0) == 0) then "zero"
            else "nonzero" end' <<<"$model")"
        case "$cost_state" in
            zero) ok "$spec: zero cost" ;;
            unknown) warn "$spec: cost data is unknown in models.dev." ;;
            nonzero)
                if [[ "$ALLOW_PAID" == "yes" ]]; then
                    input="$(jq -r '.cost.input // 0' <<<"$model")"
                    output="$(jq -r '.cost.output // 0' <<<"$model")"
                    ok "$spec: paid model (models.dev input=$input output=$output per 1M tokens)"
                else
                    err "$spec: models.dev reports a nonzero input/output cost, but profile $PROFILE is free-only."
                    failed=1
                fi
                ;;
        esac
    done < <(configured_model_candidates)

    return "$failed"
}

doctor_agents() {
    local agents_json="$TEMP_DIR/agents.json"
    local agents_err="$TEMP_DIR/agents.err"
    local id failed=0

    if ! env -u OPENCODE_CONFIG -u OPENCODE_CONFIG_CONTENT \
        OPENCODE_DISABLE_PROJECT_CONFIG=1 \
        NO_COLOR=1 \
        opencode debug agents --standalone >"$agents_json" 2>"$agents_err"; then
        cat "$agents_err" >&2
        err "OpenCode could not load the installed agent configuration."
        return 1
    fi

    for id in orchestrator architect implementer tester reviewer compaction title summary; do
        if ! jq -e --arg id "$id" 'any(.[]; .id == $id)' "$agents_json" >/dev/null; then
            err "Agent missing from the installed configuration: $id"
            failed=1
        fi
    done

    if ! (assert_agent_models "$agents_json"); then
        failed=1
    fi
    if ! (assert_effective_permissions "$agents_json"); then
        failed=1
    fi

    return "$failed"
}

doctor_config() {
    local config_json="$TEMP_DIR/config.json"
    local config_err="$TEMP_DIR/config.err"
    local mcp_output=""
    local failed=0

    if ! env -u OPENCODE_CONFIG -u OPENCODE_CONFIG_CONTENT \
        OPENCODE_DISABLE_PROJECT_CONFIG=1 \
        NO_COLOR=1 \
        opencode debug config --standalone >"$config_json" 2>"$config_err"; then
        cat "$config_err" >&2
        err "OpenCode could not load the installed config sources."
        return 1
    fi

    if jq -e '.. | objects | select(.mcp.servers.context7? != null)' "$config_json" >/dev/null; then
        ok "Context7 entry is present."
    else
        err "Context7 entry is missing from the parsed configuration."
        failed=1
    fi

    if ! (assert_effective_policies "$config_json"); then
        failed=1
    else
        ok "Provider policy matches profile $PROFILE ($ALLOWED_PROVIDERS)."
    fi

    if have timeout; then
        mcp_output="$(timeout 20 opencode mcp list 2>&1)" || true
    else
        mcp_output="$(opencode mcp list 2>&1)" || true
    fi
    if grep -qi 'context7' <<<"$mcp_output"; then
        ok "Context7 appears in the live MCP list."
    elif grep -qi 'No MCP servers configured' <<<"$mcp_output"; then
        info "Live MCP list is cold or empty; this is inconclusive in OpenCode 2.5.1. Check /mcps in a session."
    else
        warn "Could not confirm Context7 in the live MCP list; check /mcps in a session."
    fi

    return "$failed"
}

do_doctor() {
    local role version
    local failed=0

    check_platform
    make_temp_dir "atesoglu-opencode-doctor"
    info "Paths"
    CONFIG_DIR="$(resolve_config_dir)"
    STATE_DIR="$(resolve_state_dir)"
    MANIFEST_FILE="$STATE_DIR/manifest.tsv"
    PROFILE_FILE="$STATE_DIR/profile"
    printf '  config: %s\n' "$CONFIG_DIR"
    printf '  state:  %s\n' "$STATE_DIR"
    if [[ -f "$MANIFEST_FILE" ]]; then
        printf '  manifest: %s\n' "$MANIFEST_FILE"
    else
        warn "No managed manifest exists yet; run configure.sh to install the harness."
    fi

    if ! doctor_requirements "$REQUIREMENTS_FILE"; then
        failed=1
    fi
    if ! have jq; then
        fail "Doctor requires jq for agent, permission, and MCP checks."
    fi

    if ! have opencode; then
        err "opencode is required for model and agent checks."
        fail "Doctor found problems."
    fi
    version="$(opencode_version || true)"
    if [[ -z "$version" ]]; then
        err "Could not determine the OpenCode version."
        failed=1
    elif ! version_ge "$version" "2.5.1"; then
        err "OpenCode $version is older than 2.5.1."
        failed=1
    else
        ok "OpenCode $version"
    fi

    resolve_profile_selection
    load_profile_models
    validate_models_file
    load_model_catalog
    resolve_all_models

    info "Model profile"
    printf '  active:   %s\n' "$PROFILE"
    printf '  paid:     %s\n' "$ALLOW_PAID"
    printf '  allowed:  %s\n' "$ALLOWED_PROVIDERS"
    if [[ -n "$RECORDED_PROFILE" ]]; then
        printf '  recorded: %s\n' "$RECORDED_PROFILE"
    else
        printf '  recorded: (none; default %s)\n' "$DEFAULT_PROFILE"
    fi
    if [[ -n "$RECORDED_PROFILE" && "$RECORDED_PROFILE" != "$PROFILE" ]]; then
        warn "Installed profile is $RECORDED_PROFILE; evaluating $PROFILE. Run configure.sh --profile $PROFILE to apply it."
    fi

    info "Model roles"
    for role in "${MODEL_ROLES[@]}"; do
        printf '  %-13s %s\n' "$role" "$(role_selected "$role")"
    done

    if ! doctor_online_models; then
        failed=1
    fi
    if ! doctor_agents; then
        failed=1
    fi
    if ! doctor_config; then
        failed=1
    fi

    info "Language servers: not used by OpenCode V2; exclusively editor/IDE tooling."

    ((failed == 0)) || fail "Doctor found problems."
    strict_warnings
    ok "Doctor checks passed."
}

do_apply_or_check() {
    check_platform
    require_cmd git
    require_cmd jq
    require_cmd sha256sum
    require_cmd opencode

    local version
    version="$(opencode_version || true)"
    [[ -n "$version" ]] || fail "Could not determine the OpenCode version."
    version_ge "$version" "2.5.1" || fail "OpenCode $version is older than 2.5.1."

    CONFIG_DIR="$(resolve_config_dir)"
    STATE_DIR="$(resolve_state_dir)"
    MANIFEST_FILE="$STATE_DIR/manifest.tsv"
    PROFILE_FILE="$STATE_DIR/profile"
    BACKUP_STAMP="$(date -u +%Y%m%dT%H%M%SZ)-$$"
    BACKUP_DIR="$STATE_DIR/backups/$BACKUP_STAMP"

    resolve_profile_selection
    load_profile_models
    validate_models_file
    load_model_catalog
    resolve_all_models
    render_payload
    collect_entries
    read_manifest

    if [[ "$MODE" == "check" ]]; then
        do_check
        return 0
    fi

    validate_stage
    plan_apply
    apply_plan
    if ((DRY_RUN == 0)); then
        write_profile_state
    fi
}

main() {
    parse_args "$@"
    case "$MODE" in
        doctor) do_doctor ;;
        uninstall) do_uninstall ;;
        check | apply) do_apply_or_check ;;
        *) die "Unknown mode: $MODE" ;;
    esac
}

main "$@"
