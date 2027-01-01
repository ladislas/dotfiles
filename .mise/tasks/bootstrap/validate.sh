#!/bin/bash -p
#MISE description="Validate bootstrap behavior in a redirected-home sandbox"
set -euo pipefail

# Keep only command discovery for gh. Deny network even to absolute executables.
exec /usr/bin/env -i PATH="$PATH" /usr/bin/sandbox-exec -p '(version 1)(allow default)(deny network*)' \
  ./scripts/validate_bootstrap.sh
