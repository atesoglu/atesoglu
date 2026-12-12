#!/usr/bin/env bash
# Reads requirements.tsv and produces the dependency report used by --doctor.
# Provisioning is intentionally out of scope for configure.sh.

if [[ -n "${_ATESOGLU_OPENCODE_REQUIREMENTS_SH:-}" ]]; then
    return 0
fi
_ATESOGLU_OPENCODE_REQUIREMENTS_SH=1

REQ_COMMANDS=()
REQ_REQUIRED=()
REQ_MIN_VERSIONS=()
REQ_PURPOSES=()

read_requirements() {
    local file="$1"
    local command required min_version purpose
    REQ_COMMANDS=()
    REQ_REQUIRED=()
    REQ_MIN_VERSIONS=()
    REQ_PURPOSES=()

    [[ -r "$file" ]] || fail "Requirements file not found: $file"

    while IFS=$'\t' read -r command required min_version purpose; do
        [[ -z "$command" || "$command" == \#* ]] && continue
        if [[ -z "$required" || -z "$min_version" || -z "$purpose" ]]; then
            fail "Malformed requirements.tsv entry for command: ${command:-<missing>}"
        fi
        case "$required" in
            yes | no) ;;
            *) fail "requirements.tsv has an invalid required flag for $command: $required" ;;
        esac
        REQ_COMMANDS+=("$command")
        REQ_REQUIRED+=("$required")
        REQ_MIN_VERSIONS+=("$min_version")
        REQ_PURPOSES+=("$purpose")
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
        cargo) output="$(cargo --version 2>/dev/null || true)" ;;
        rustfmt) output="$(rustfmt --version 2>/dev/null || true)" ;;
        gofmt) output="present (go tool)" ;;
        clang | clang-format | clang-tidy) output="$("$command" --version 2>/dev/null || true)" ;;
        shfmt) output="$(shfmt --version 2>/dev/null || true)" ;;
        shellcheck) output="$(shellcheck --version 2>/dev/null || true)" ;;
        gh) output="$(gh --version 2>/dev/null || true)" ;;
        az) output="$(az version 2>/dev/null || true)" ;;
        prettier) output="$(prettier --version 2>/dev/null || true)" ;;
        markdownlint-cli2) output="$(markdownlint-cli2 --version 2>/dev/null || true)" ;;
        *) output="$("$command" --version 2>/dev/null | head -n1 || true)" ;;
    esac
    printf '%s\n' "$output"
}

doctor_requirements() {
    local requirements_file="$1"
    local index command required label min_version purpose version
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

        if ! have "$command"; then
            if [[ "$required" == "yes" ]]; then
                err "$command ($label, $purpose): missing"
                missing_required=1
            else
                warn "$command ($label, $purpose): missing"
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
                    err "$command ($label, $purpose): version not parseable ($version), need >= $min_version"
                    missing_required=1
                else
                    warn "$command ($label, $purpose): version not parseable ($version), need >= $min_version"
                fi
            elif ! version_ge "$parsed" "$min_version"; then
                if [[ "$required" == "yes" ]]; then
                    err "$command ($label, $purpose): $parsed < $min_version"
                    missing_required=1
                else
                    warn "$command ($label, $purpose): $parsed < $min_version"
                fi
            fi
        fi

        ok "$command ($label, $purpose): $version"
    done

    ((missing_required == 0))
}
