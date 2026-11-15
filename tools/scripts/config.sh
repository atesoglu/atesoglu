#!/usr/bin/env bash
# Validate the optional Compose files against .env-sample without starting
# containers. The default stack path is plain podman run and does not need this.
set -euo pipefail

cd "$(dirname "$(readlink -f "$0")")/../.."
# shellcheck source=tools/scripts/lib/compose.sh
source tools/scripts/lib/compose.sh

resolve_compose
COMPOSE_ENV_FILE=.env-sample compose config --quiet
