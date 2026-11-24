#!/usr/bin/env bash
# Lance App Repair.
#  1. ~/Applications/App Repair.app si elle est installée,
#  2. sinon le build AppRepair/build/App Repair.app,
#  3. sinon (aucun .app) la version de développement compilée à la volée.
set -euo pipefail
ROOT="$(cd "$(dirname "$0")" && pwd)"

for APP in "$HOME/Applications/App Repair.app" "$ROOT/AppRepair/build/App Repair.app"; do
  if [ -d "$APP" ]; then
    echo "Ouverture de : $APP"
    open "$APP"
    exit 0
  fi
done

echo "Aucun .app trouvé : lancement de la version de développement."
cd "$ROOT/AppRepair"
echo "Compilation (si nécessaire)…"
if ! swift build -c release --product AppRepairGUI 2>&1 | grep -E "error:|Build complete|Compiling"; then
  echo "La compilation a échoué. Détails : cd AppRepair && swift build -c release"; exit 1
fi
BIN="$(swift build -c release --show-bin-path)/AppRepairGUI"
[ -x "$BIN" ] || { echo "Exécutable introuvable : $BIN"; exit 1; }
pkill -f "/AppRepairGUI$" 2>/dev/null || true
nohup "$BIN" >/tmp/apprepair-gui.log 2>&1 &
disown
echo "App Repair lancée (journal de démarrage : /tmp/apprepair-gui.log)."
