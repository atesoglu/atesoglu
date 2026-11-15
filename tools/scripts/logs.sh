#!/usr/bin/env bash
# Usage: tools/scripts/logs.sh [service ...]
set -euo pipefail

cd "$(dirname "$(readlink -f "$0")")/../.."
# shellcheck source=tools/scripts/lib/compose.sh
source tools/scripts/lib/compose.sh

resolve_compose
require_runtime
compose logs --follow --tail 100 "$@"
