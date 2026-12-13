#!/usr/bin/env bash
# Model loading, profile-policy validation, catalog resolution, and rendered
# model assertions for tools/opencode/configure.sh.

if [[ -n "${_ATESOGLU_OPENCODE_MODELS_SH:-}" ]]; then
    return 0
fi
_ATESOGLU_OPENCODE_MODELS_SH=1

MODEL_ROLES=(BUILD ORCHESTRATOR ARCHITECT IMPLEMENTER TESTER REVIEWER FAST VISION)

CATALOG_MODELS=()
CATALOG_OK=0
declare -A CATALOG_INDEX=()

MODEL_BUILD=""
MODEL_ROOT=""
MODEL_ORCHESTRATOR=""
MODEL_ARCHITECT=""
MODEL_IMPLEMENTER=""
MODEL_TESTER=""
MODEL_REVIEWER=""
MODEL_FAST=""
MODEL_VISION=""

P_MODEL_PROVIDER=""
P_MODEL_ID=""
P_MODEL_VARIANT=""
RESOLVED_MODEL=""

PROFILE=""
DEFAULT_PROFILE=""
ALLOWED_PROVIDERS=""
ALLOW_PAID=""
FREE_PROVIDERS=""
MANUAL_ONLY_PROVIDERS=""

load_models_file() {
    local file="$1"
    [[ -r "$file" ]] || fail "Model map not found: $file"
    # shellcheck disable=SC1090
    source "$file"
}

provider_in_list() {
    local needle="$1"
    local list="$2"
    local item
    local -a items

    IFS=' ' read -r -a items <<<"$list"
    for item in "${items[@]}"; do
        [[ "$item" == "$needle" ]] && return 0
    done
    return 1
}

validate_provider_list() {
    local label="$1"
    local value="$2"
    local provider
    local -a providers

    IFS=' ' read -r -a providers <<<"$value"
    for provider in "${providers[@]}"; do
        [[ "$provider" =~ ^[a-z0-9][a-z0-9._-]*$ ]] \
            || fail "Profile $PROFILE has an invalid provider in $label: $provider"
    done
}

validate_profile_policy() {
    local provider
    local -a providers
    local -A seen=()

    [[ -n "${DEFAULT_PROFILE:-}" ]] || fail "DEFAULT_PROFILE is not set."
    is_valid_profile_name "$DEFAULT_PROFILE" || fail "Invalid DEFAULT_PROFILE: $DEFAULT_PROFILE"
    [[ -n "${PROFILE:-}" ]] || fail "Model profile is not set."
    [[ -n "${ALLOWED_PROVIDERS:-}" ]] || fail "Profile $PROFILE is missing ALLOWED_PROVIDERS."
    case "${ALLOW_PAID:-}" in
        yes | no) ;;
        *) fail "Profile $PROFILE has invalid ALLOW_PAID: ${ALLOW_PAID:-<missing>} (expected yes or no)" ;;
    esac

    validate_provider_list "ALLOWED_PROVIDERS" "$ALLOWED_PROVIDERS"
    IFS=' ' read -r -a providers <<<"$ALLOWED_PROVIDERS"
    ((${#providers[@]} > 0)) || fail "Profile $PROFILE has an empty ALLOWED_PROVIDERS."
    for provider in "${providers[@]}"; do
        [[ -z "${seen[$provider]:-}" ]] || fail "Profile $PROFILE lists duplicate provider '$provider' in ALLOWED_PROVIDERS."
        seen["$provider"]=1
    done

    validate_provider_list "FREE_PROVIDERS" "${FREE_PROVIDERS:-}"
    validate_provider_list "MANUAL_ONLY_PROVIDERS" "${MANUAL_ONLY_PROVIDERS:-}"
}

validate_model_spec() {
    local spec="$1"
    local base variant provider

    [[ -n "$spec" ]] || fail "Empty model candidate in models.env"
    base="${spec%%#*}"
    [[ "$base" =~ ^([A-Za-z0-9][A-Za-z0-9._-]*)/([A-Za-z0-9][A-Za-z0-9._:/@-]*)$ ]] \
        || fail "Invalid model ID: $spec"
    provider="${BASH_REMATCH[1]}"

    provider_in_list "$provider" "$ALLOWED_PROVIDERS" \
        || fail "Profile $PROFILE does not allow provider '$provider': $spec"
    if provider_in_list "$provider" "${MANUAL_ONLY_PROVIDERS:-}"; then
        fail "Provider '$provider' is manual-only and cannot be assigned to a role: $spec"
    fi
    if [[ "$ALLOW_PAID" == "no" ]] && ! provider_in_list "$provider" "${FREE_PROVIDERS:-}"; then
        fail "Profile $PROFILE is free-only; provider '$provider' is not in FREE_PROVIDERS: $spec"
    fi

    if [[ "$spec" == *#* ]]; then
        variant="${spec#*#}"
        [[ -n "$variant" && "$variant" =~ ^[A-Za-z0-9._-]+$ ]] || fail "Invalid model variant: $spec"
    fi
}

validate_models_file() {
    local role value candidate
    local -a candidates

    validate_profile_policy
    for role in "${MODEL_ROLES[@]}"; do
        value="${!role:-}"
        if [[ "$role" == "VISION" && -z "$value" ]]; then
            continue
        fi
        [[ -n "$value" ]] || fail "models.env is missing $role"
        IFS=' ' read -r -a candidates <<<"$value"
        ((${#candidates[@]} > 0)) || fail "models.env $role has no candidates"
        for candidate in "${candidates[@]}"; do
            validate_model_spec "$candidate"
        done
    done
}

load_model_catalog() {
    local output
    CATALOG_MODELS=()
    CATALOG_INDEX=()
    CATALOG_OK=0

    if [[ -n "${ATESOGLU_OPENCODE_CATALOG:-}" ]]; then
        [[ -r "$ATESOGLU_OPENCODE_CATALOG" ]] || fail "Catalog override is not readable: $ATESOGLU_OPENCODE_CATALOG"
        mapfile -t CATALOG_MODELS <"$ATESOGLU_OPENCODE_CATALOG"
        if ((${#CATALOG_MODELS[@]} > 0)); then
            CATALOG_OK=1
        fi
    elif output="$(opencode models --standalone 2>/dev/null)"; then
        mapfile -t CATALOG_MODELS <<<"$output"
        if ((${#CATALOG_MODELS[@]} > 0)); then
            CATALOG_OK=1
        fi
    fi

    if ((CATALOG_OK == 0)); then
        warn "opencode models --standalone failed or returned no models; using primary models and skipping catalog resolution."
        return 0
    fi

    local model
    for model in "${CATALOG_MODELS[@]}"; do
        [[ -n "$model" ]] && CATALOG_INDEX["$model"]=1
    done
}

model_base_of() {
    local spec="$1"
    printf '%s\n' "${spec%%#*}"
}

model_variant_of() {
    local spec="$1"
    if [[ "$spec" == *#* ]]; then
        printf '%s\n' "${spec#*#}"
    else
        printf '%s\n' ""
    fi
}

parse_model_spec() {
    local spec="$1"
    [[ "$spec" == */* ]] || fail "Model is missing a provider: $spec"
    P_MODEL_PROVIDER="${spec%%/*}"
    local rest="${spec#*/}"
    P_MODEL_ID="${rest%%#*}"
    P_MODEL_VARIANT=""
    if [[ "$rest" == *#* ]]; then
        P_MODEL_VARIANT="${rest#*#}"
    fi
}

# Selects the first available candidate for a role into RESOLVED_MODEL. When the
# catalog is unavailable, this falls back to the primary and adds a warning. A
# required role with no available candidate is a hard failure. This avoids
# command substitution so warnings and failures stay in the caller's shell.
resolve_role() {
    local role="$1"
    local value="$2"
    local required="$3"
    local candidate primary base
    local index=0
    local -a candidates

    RESOLVED_MODEL=""
    IFS=' ' read -r -a candidates <<<"$value"
    ((${#candidates[@]} > 0)) || {
        if ((required)); then
            fail "$role has no candidates in models.env"
        fi
        warn "$role has no candidates in models.env; skipping."
        return 1
    }

    primary="${candidates[0]}"
    for candidate in "${candidates[@]}"; do
        index=$((index + 1))
        if ((CATALOG_OK == 0)); then
            RESOLVED_MODEL="$primary"
            return 0
        fi
        base="$(model_base_of "$candidate")"
        if [[ -n "${CATALOG_INDEX[$base]:-}" ]]; then
            if ((index > 1)); then
                warn "$role: preferred model $primary is unavailable; selected $candidate"
            fi
            RESOLVED_MODEL="$candidate"
            return 0
        fi
    done

    if ((required)); then
        fail "$role: none of these configured models are available: $value"
    fi
    warn "$role: none of these configured models are available: $value"
    return 1
}

resolve_all_models() {
    resolve_role BUILD "$BUILD" 1
    MODEL_BUILD="$RESOLVED_MODEL"
    resolve_role FAST "$FAST" 1
    MODEL_FAST="$RESOLVED_MODEL"
    resolve_role ORCHESTRATOR "$ORCHESTRATOR" 1
    MODEL_ORCHESTRATOR="$RESOLVED_MODEL"
    resolve_role ARCHITECT "$ARCHITECT" 1
    MODEL_ARCHITECT="$RESOLVED_MODEL"
    resolve_role IMPLEMENTER "$IMPLEMENTER" 1
    MODEL_IMPLEMENTER="$RESOLVED_MODEL"
    resolve_role TESTER "$TESTER" 1
    MODEL_TESTER="$RESOLVED_MODEL"
    resolve_role REVIEWER "$REVIEWER" 1
    MODEL_REVIEWER="$RESOLVED_MODEL"
    if resolve_role VISION "${VISION:-}" 0; then
        MODEL_VISION="$RESOLVED_MODEL"
    else
        MODEL_VISION=""
    fi
    # MODEL_ROOT is substituted into the config template by configure.sh.
    # shellcheck disable=SC2034
    MODEL_ROOT="$(model_base_of "$MODEL_BUILD")"
}

role_candidates() {
    case "$1" in
        BUILD) printf '%s\n' "$BUILD" ;;
        ORCHESTRATOR) printf '%s\n' "$ORCHESTRATOR" ;;
        ARCHITECT) printf '%s\n' "$ARCHITECT" ;;
        IMPLEMENTER) printf '%s\n' "$IMPLEMENTER" ;;
        TESTER) printf '%s\n' "$TESTER" ;;
        REVIEWER) printf '%s\n' "$REVIEWER" ;;
        FAST) printf '%s\n' "$FAST" ;;
        VISION) printf '%s\n' "${VISION:-}" ;;
        *) die "Unknown model role: $1" ;;
    esac
}

role_selected() {
    case "$1" in
        BUILD) printf '%s\n' "$MODEL_BUILD" ;;
        ORCHESTRATOR) printf '%s\n' "$MODEL_ORCHESTRATOR" ;;
        ARCHITECT) printf '%s\n' "$MODEL_ARCHITECT" ;;
        IMPLEMENTER) printf '%s\n' "$MODEL_IMPLEMENTER" ;;
        TESTER) printf '%s\n' "$MODEL_TESTER" ;;
        REVIEWER) printf '%s\n' "$MODEL_REVIEWER" ;;
        FAST) printf '%s\n' "$MODEL_FAST" ;;
        VISION) printf '%s\n' "$MODEL_VISION" ;;
        *) die "Unknown model role: $1" ;;
    esac
}

configured_model_candidates() {
    local role candidate
    local -a candidates
    for role in "${MODEL_ROLES[@]}"; do
        while IFS= read -r candidate; do
            [[ -n "$candidate" ]] && printf '%s\n' "$candidate"
        done < <(role_candidates "$role" | tr ' ' '\n')
    done | sort -u
}

# Renders the provider allowlist for the active profile. OpenCode policies use
# last-match-wins, so the deny-all rule is always first and the profile allows
# override it. The generated lines end with commas because they are followed by
# the static shell policy block in the template.
render_provider_policy_rules() {
    local provider
    local -a providers

    printf '%s\n' '    // Deny every provider first, then allow the active profile.'
    printf '%s\n' '    { "action": "provider.use", "resource": "*", "effect": "deny" },'
    IFS=' ' read -r -a providers <<<"$ALLOWED_PROVIDERS"
    for provider in "${providers[@]}"; do
        printf '    { "action": "provider.use", "resource": "%s", "effect": "allow" },\n' "$provider"
    done
}

assert_agent_models() {
    local agents_json="$1"
    local index id spec
    local -a ids=(
        build
        plan
        explore
        general
        title
        summary
        compaction
        orchestrator
        architect
        implementer
        tester
        reviewer
    )
    local -a specs=(
        "$MODEL_BUILD"
        "$MODEL_FAST"
        "$MODEL_FAST"
        "$MODEL_FAST"
        "$MODEL_FAST"
        "$MODEL_FAST"
        "$MODEL_FAST"
        "$MODEL_ORCHESTRATOR"
        "$MODEL_ARCHITECT"
        "$MODEL_IMPLEMENTER"
        "$MODEL_TESTER"
        "$MODEL_REVIEWER"
    )

    [[ -s "$agents_json" ]] || fail "Agent metadata is empty: $agents_json"
    jq -e 'type == "array"' "$agents_json" >/dev/null || fail "Agent metadata is not a JSON array: $agents_json"

    for index in "${!ids[@]}"; do
        id="${ids[$index]}"
        spec="${specs[$index]}"
        parse_model_spec "$spec"
        if ! jq -e \
            --arg id "$id" \
            --arg provider "$P_MODEL_PROVIDER" \
            --arg model "$P_MODEL_ID" \
            --arg variant "$P_MODEL_VARIANT" \
            '.[] | select(.id == $id)
             | (.model != null
                and .model.providerID == $provider
                and .model.id == $model
                and ((.model.variant // "") == $variant))' \
            "$agents_json" >/dev/null; then
            fail "Agent $id did not load the expected model ($spec)."
        fi
    done
}
