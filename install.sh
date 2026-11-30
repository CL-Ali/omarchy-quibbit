#!/usr/bin/env bash
# Manual setup. The plugin does this by itself when it is enabled.
set -euo pipefail
ROOT="$(cd "$(dirname "$0")" && pwd)"
exec "$ROOT/bin/quibbit-bridge" setup --json
