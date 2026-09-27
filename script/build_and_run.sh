#!/usr/bin/env bash
set -euo pipefail

# Keep the historical Run entrypoint, using the signed bundle target that
# embeds the frameworks linked by the current executable.
ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
exec "$ROOT_DIR/scripts/build-and-run.sh" "$@"
