#!/usr/bin/env bash
# shellcheck source-path=SCRIPTDIR
# Fedora-first provisioning entry point for the atesoglu development environment.
#
# Check is the default; only --apply changes the machine. Provisioning is a
# human-run command because it may use sudo.

set -Eeuo pipefail

SCRIPT_DIR="$(cd -- "$(dirname -- "$(readlink -f -- "${BASH_SOURCE[0]}")")" && pwd -P)"
REPO_ROOT="$(cd -- "$SCRIPT_DIR/../.." && pwd -P)"
export REPO_ROOT

# shellcheck source=lib/common.sh
source "$SCRIPT_DIR/lib/common.sh"
# shellcheck source=lib/requirements.sh
source "$SCRIPT_DIR/lib/requirements.sh"
# shellcheck source=lib/provision.sh
source "$SCRIPT_DIR/lib/provision.sh"

main "$@"
