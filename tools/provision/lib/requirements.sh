#!/usr/bin/env bash
# Shared requirements.tsv parser for provisioning and configure.sh --doctor.
#
# The caller provides fail(), have(), parse_version(), version_ge(), and the
# logging helpers used by doctor_requirements() (info, ok, warn, err).

if [[ -n "${_ATESOGLU_PROVISION_REQUIREMENTS_SH:-}" ]]; then
    return 0
fi
_ATESOGLU_PROVISION_REQUIREMENTS_SH=1

REQ_COMMANDS=()
REQ_REQUIRED=()
REQ_MIN_VERSIONS=()
REQ_PURPOSES=()
REQ_GROUPS=()
REQ_SOURCES=()
REQ_SPECS=()

read_requirements() {
    local file="$1"
    local command required min_version purpose group source spec extra
    REQ_COMMANDS=()
    REQ_REQUIRED=()
    REQ_MIN_VERSIONS=()
    REQ_PURPOSES=()
    REQ_GROUPS=()
    REQ_SOURCES=()
    REQ_SPECS=()

    [[ -r "$file" ]] || fail "Requirements file not found: $file"

    while IFS=$'\t' read -r command required min_version purpose group source spec extra; do
        [[ -z "$command" || "$command" == \#* ]] && continue
        if [[ -z "$required" || -z "$min_version" || -z "$purpose" || -z "$group" || -z "$source" || -z "$spec" || -n "$extra" ]]; then
            fail "Malformed requirements.tsv entry for command: ${command:-<missing>} (expected 7 tab-separated fields)"
        fi
        case "$required" in
        yes | no) ;;
        *) fail "requirements.tsv has an invalid required flag for $command: $required" ;;
        esac
        case "$source" in
        opencode | dnf | microsoft | tarball | npm | rustup | dotnet-install | go-install | provided) ;;
        *) fail "requirements.tsv has an unsupported source for $command: $source" ;;
        esac
        if [[ "$min_version" != "any" && ! "$min_version" =~ ^[0-9]+\.[0-9]+\.[0-9]+$ ]]; then
            fail "requirements.tsv has an invalid minimum version for $command: $min_version"
        fi
        REQ_COMMANDS+=("$command")
        REQ_REQUIRED+=("$required")
        REQ_MIN_VERSIONS+=("$min_version")
        REQ_PURPOSES+=("$purpose")
        REQ_GROUPS+=("$group")
        REQ_SOURCES+=("$source")
        REQ_SPECS+=("$spec")
    done <"$file"

    ((${#REQ_COMMANDS[@]} > 0)) || fail "requirements.tsv contains no entries."
}

command_version() {
    local command="$1"
    local output=""
    case "$command" in
    opencode) output="$(opencode --version 2>/dev/null || true)" ;;
    git) output="$(git --version 2>/dev/null || true)" ;;
    jq) output="$(jq --version 2>/dev/null || true)" ;;
    go) output="$(go version 2>/dev/null || true)" ;;
    dotnet) output="$(dotnet --version 2>/dev/null || true)" ;;
    node) output="$(node --version 2>/dev/null || true)" ;;
    npm) output="$(npm --version 2>/dev/null || true)" ;;
    cargo) output="$(cargo --version 2>/dev/null || true)" ;;
    rustfmt) output="$(rustfmt --version 2>/dev/null || true)" ;;
    gofmt) output="present (go tool)" ;;
    clang | clang-format | clang-tidy) output="$("$command" --version 2>/dev/null || true)" ;;
    shfmt) output="$(shfmt --version 2>/dev/null || true)" ;;
    shellcheck) output="$(shellcheck --version 2>/dev/null || true)" ;;
    gh) output="$(gh --version 2>/dev/null || true)" ;;
    az) output="$(az version --query '"azure-cli"' --output tsv 2>/dev/null || true)" ;;
    prettier) output="$(prettier --version 2>/dev/null || true)" ;;
    markdownlint-cli2) output="$(markdownlint-cli2 --version 2>/dev/null || true)" ;;
    podman) output="$(podman --version 2>/dev/null || true)" ;;
    python3) output="$(python3 --version 2>/dev/null || true)" ;;
    code) output="$(code --version 2>/dev/null || true)" ;;
    *) output="$("$command" --version 2>/dev/null | head -n1 || true)" ;;
    esac
    printf '%s\n' "$output"
}

doctor_requirements() {
    local requirements_file="$1"
    local index command required label min_version purpose group version
    local missing_required=0

    read_requirements "$requirements_file"
    info "Dependencies"
    for index in "${!REQ_COMMANDS[@]}"; do
        command="${REQ_COMMANDS[$index]}"
        required="${REQ_REQUIRED[$index]}"
        if [[ "$required" == "yes" ]]; then
            label="required"
        else
            label="optional"
        fi
        min_version="${REQ_MIN_VERSIONS[$index]}"
        purpose="${REQ_PURPOSES[$index]}"
        group="${REQ_GROUPS[$index]}"

        if ! have "$command"; then
            if [[ "$required" == "yes" ]]; then
                err "$command ($label, $group, $purpose): missing"
                missing_required=1
            else
                warn "$command ($label, $group, $purpose): missing"
            fi
            continue
        fi

        version="$(command_version "$command")"
        if [[ -z "$version" ]]; then
            version="present"
        else
            version="$(printf '%s\n' "$version" | head -n1)"
        fi

        if [[ "$min_version" != "any" ]]; then
            local parsed
            parsed="$(parse_version "$version")"
            if [[ -z "$parsed" || ! "$parsed" =~ ^[0-9]+\.[0-9]+\.[0-9]+$ ]]; then
                if [[ "$required" == "yes" ]]; then
                    err "$command ($label, $group, $purpose): version not parseable ($version), need >= $min_version"
                    missing_required=1
                else
                    warn "$command ($label, $group, $purpose): version not parseable ($version), need >= $min_version"
                fi
            elif ! version_ge "$parsed" "$min_version"; then
                if [[ "$required" == "yes" ]]; then
                    err "$command ($label, $group, $purpose): $parsed < $min_version"
                    missing_required=1
                else
                    warn "$command ($label, $group, $purpose): $parsed < $min_version"
                fi
            fi
        fi

        ok "$command ($label, $group, $purpose): $version"
    done

    ((missing_required == 0))
}
