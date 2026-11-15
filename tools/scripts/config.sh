#!/usr/bin/env bash
# Validate the Compose files against .env-sample without starting containers.
set -euo pipefail

cd "$(dirname "$(readlink -f "$0")")/../.."
# shellcheck source=tools/scripts/lib/compose.sh
source tools/scripts/lib/compose.sh

resolve_compose
COMPOSE_ENV_FILE=.env-sample compose config --quiet
