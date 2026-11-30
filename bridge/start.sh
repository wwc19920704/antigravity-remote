#!/usr/bin/env bash
# Start Antigravity Remote Bridge Server (macOS / Linux)
# Run this inside an Antigravity integrated terminal so ANTIGRAVITY_LS_ADDRESS and ANTIGRAVITY_CSRF_TOKEN are inherited.
set -euo pipefail
cd "$(dirname "$0")"
exec node ./server.js
