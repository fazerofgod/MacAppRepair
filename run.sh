#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")"

PYTHON="$(command -v python3)" || { echo "python3 introuvable" >&2; exit 1; }
exec "$PYTHON" macos_app_repair.py "$@"
