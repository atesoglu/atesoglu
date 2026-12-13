#!/usr/bin/env bash
# Validate the optional Compose files against .env-sample without starting
# containers. The default stack path is plain podman run and does not need this.
set -euo pipefail

SCRIPT_DIR="$(cd -- "$(dirname -- "$(readlink -f -- "${BASH_SOURCE[0]}")")" && pwd -P)"
# shellcheck source-path=SCRIPTDIR
# shellcheck source=../lib/compose.sh
source "$SCRIPT_DIR/../lib/compose.sh"

resolve_compose
COMPOSE_ENV_FILE="$REPO_ROOT/.env-sample" compose config --quiet
