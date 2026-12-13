#!/usr/bin/env bash
# shellcheck source-path=SCRIPTDIR
# Developer check for a model profile.
#
# Verifies every configured candidate against:
#   - `opencode models --standalone` in an isolated home (clean-install view)
#   - https://models.dev/api.json (variant and cost)
#
# A fallback candidate that a clean install does not offer is reported but is
# not a failure, because every role only needs one available candidate.
#
# Requires curl, jq, opencode, and network access.

set -Eeuo pipefail
IFS=$'\n\t'

SCRIPT_DIR="$(cd -- "$(dirname -- "$(readlink -f -- "${BASH_SOURCE[0]}")")" && pwd)"
OPENCODE_DIR="$(cd -- "$SCRIPT_DIR/.." && pwd)"
MODELS_FILE="${ATESOGLU_OPENCODE_MODELS:-$OPENCODE_DIR/models.env}"

# shellcheck source=../lib/common.sh
source "$OPENCODE_DIR/lib/common.sh"
# shellcheck source=../lib/models.sh
source "$OPENCODE_DIR/lib/models.sh"

usage() {
    cat <<'EOF'
Usage: tools/opencode/tests/model-variants.sh [--profile NAME]

Check every role candidate for a profile against the clean OpenCode catalog and
models.dev. Without --profile, OPENCODE_PROFILE then the default profile is used.

Requires curl, jq, opencode, and network access.
EOF
}

parse_args() {
    while (($# > 0)); do
        case "$1" in
            --profile)
                (($# >= 2)) || die "--profile requires a value."
                PROFILE_OVERRIDE="$2"
                is_valid_profile_name "$PROFILE_OVERRIDE" \
                    || die "Invalid profile name: $PROFILE_OVERRIDE"
                shift
                ;;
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
}

main() {
    PROFILE_OVERRIDE=""
    parse_args "$@"

    require_cmd opencode
    require_cmd curl
    require_cmd jq

    if [[ -n "$PROFILE_OVERRIDE" ]]; then
        # Read by models.env when it computes PROFILE.
        # shellcheck disable=SC2034
        OPENCODE_PROFILE="$PROFILE_OVERRIDE"
    fi

    make_temp_dir "atesoglu-opencode-model-variants"
    local api="$TEMP_DIR/models-dev.json"
    local catalog="$TEMP_DIR/models.txt"
    local spec base variant provider model_id model cost_state role value candidate selected input output
    local failures=0
    local -a candidates

    load_models_file "$MODELS_FILE"
    validate_models_file
    info "Profile: $PROFILE (paid: $ALLOW_PAID; allowed: $ALLOWED_PROVIDERS)"

    mkdir -p "$TEMP_DIR/home/.config/opencode" "$TEMP_DIR/data" "$TEMP_DIR/cache" "$TEMP_DIR/state" "$TEMP_DIR/tmp"
    if ! env -u OPENCODE_CONFIG -u OPENCODE_CONFIG_CONTENT \
        HOME="$TEMP_DIR/home" \
        XDG_CONFIG_HOME="$TEMP_DIR/home/.config" \
        XDG_DATA_HOME="$TEMP_DIR/data" \
        XDG_CACHE_HOME="$TEMP_DIR/cache" \
        XDG_STATE_HOME="$TEMP_DIR/state" \
        TMPDIR="$TEMP_DIR/tmp" \
        OPENCODE_CONFIG_DIR="$TEMP_DIR/home/.config/opencode" \
        OPENCODE_DISABLE_PROJECT_CONFIG=1 \
        opencode models --standalone >"$catalog" 2>"$TEMP_DIR/models.err"; then
        cat "$TEMP_DIR/models.err" >&2
        fail "opencode models --standalone failed."
    fi

    if ! curl -fsSL --max-time 30 -o "$api" "https://models.dev/api.json"; then
        fail "Could not download https://models.dev/api.json."
    fi
    if ! jq -e 'type == "object"' "$api" >/dev/null 2>&1; then
        fail "models.dev did not return the expected provider catalog."
    fi

    info "Role coverage in a clean catalog"
    for role in "${MODEL_ROLES[@]}"; do
        value="$(role_candidates "$role")"
        if [[ -z "$value" ]]; then
            if [[ "$role" == "VISION" ]]; then
                continue
            fi
            err "$role has no candidates in models.env"
            failures=$((failures + 1))
            continue
        fi

        IFS=' ' read -r -a candidates <<<"$value"
        selected=""
        for candidate in "${candidates[@]}"; do
            if grep -Fxq -- "$(model_base_of "$candidate")" "$catalog"; then
                selected="$candidate"
                break
            fi
        done
        if [[ -n "$selected" ]]; then
            ok "$role selects $selected"
        elif [[ "$role" == "VISION" ]]; then
            warn "$role has no available candidate; vision overrides are optional."
        else
            err "$role has no candidate available in a clean catalog: $value"
            failures=$((failures + 1))
        fi
    done

    info "Configured candidates"
    while IFS= read -r spec; do
        [[ -n "$spec" ]] || continue
        base="$(model_base_of "$spec")"
        variant="$(model_variant_of "$spec")"
        provider="${base%%/*}"
        model_id="${base#*/}"

        if ! grep -Fxq -- "$base" "$catalog"; then
            warn "$spec: not offered by a clean install; fallback only on this host"
            continue
        fi

        if ! jq -e --arg provider "$provider" 'has($provider)' "$api" >/dev/null 2>&1; then
            warn "$spec: provider '$provider' is not listed in models.dev; variant and cost checks skipped"
            continue
        fi
        model="$(jq -c --arg provider "$provider" --arg base "$model_id" \
            '.[$provider].models[$base] // empty' "$api")"
        if [[ -z "$model" ]]; then
            warn "$spec: base model is missing from models.dev; variant and cost checks skipped"
            continue
        fi

        if [[ -n "$variant" ]]; then
            if ! jq -e --arg v "$variant" \
                '([.reasoning_options[]? | select(.type == "effort") | .values[]] | index($v)) != null' \
                <<<"$model" >/dev/null; then
                err "$spec: variant #$variant is not advertised by models.dev"
                failures=$((failures + 1))
                continue
            fi
        fi

        cost_state="$(jq -r '
            if (.cost.input == null and .cost.output == null) then "unknown"
            elif ((.cost.input // 0) == 0 and (.cost.output // 0) == 0) then "zero"
            else "nonzero" end' <<<"$model")"
        case "$cost_state" in
            zero) ok "$spec: base + variant + zero cost" ;;
            unknown) warn "$spec: cost data is unknown in models.dev" ;;
            nonzero)
                if [[ "$ALLOW_PAID" == "yes" ]]; then
                    input="$(jq -r '.cost.input // 0' <<<"$model")"
                    output="$(jq -r '.cost.output // 0' <<<"$model")"
                    ok "$spec: paid model (input=$input output=$output per 1M tokens)"
                else
                    err "$spec: models.dev reports a nonzero input/output cost"
                    failures=$((failures + 1))
                fi
                ;;
        esac
    done < <(configured_model_candidates)

    if ((failures > 0)); then
        fail "$failures model check(s) failed."
    fi
    if ((${#WARNINGS[@]} > 0)); then
        printf '%d warning(s); inspect the output above.\n' "${#WARNINGS[@]}"
    fi
    ok "All required roles have an available model for profile $PROFILE."
}

main "$@"
