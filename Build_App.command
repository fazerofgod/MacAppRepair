#!/usr/bin/env bash
# Fabrique AppRepair/build/App Repair.app (dépendances vérifiées, signature « AppRepair Local » ou ad-hoc), puis l'ouvre.
# Pour l'installer dans ~/Applications : bash AppRepair/Packaging/build_app.sh --install
set -euo pipefail
ROOT="$(cd "$(dirname "$0")" && pwd)"
bash "$ROOT/AppRepair/Packaging/build_app.sh" "$@"
pkill -x AppRepair 2>/dev/null || true
open "$ROOT/AppRepair/build/App Repair.app"
