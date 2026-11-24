#!/usr/bin/env bash
# Construit « App Repair.app » (sans Xcode). Options : --install, --dmg, --native
# Par défaut : binaire universel (arm64 + x86_64). --native : arch de la machine seulement (rapide).
set -euo pipefail

HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT="$(cd "$HERE/.." && pwd)"
BUILD="$ROOT/build"
APP="$BUILD/App Repair.app"
INSTALL=0; DMG=0; NATIVE=0
for a in "$@"; do
  case "$a" in
    --install) INSTALL=1 ;;
    --dmg) DMG=1 ;;
    --native) NATIVE=1 ;;
    *) echo "Option inconnue : $a (attendu : --install, --dmg, --native)" >&2; exit 2 ;;
  esac
done

cd "$ROOT"
if [[ $NATIVE -eq 1 ]]; then ARCHS=("$(uname -m)"); else ARCHS=(arm64 x86_64); fi
echo "==> Compilation (release : ${ARCHS[*]})"
# --arch multiple exige XCBuild (absent avec les CLT) : un build par triple, puis lipo.
MIN_OS="14.0"
STAGE="$BUILD/stage"
rm -rf "$STAGE"; mkdir -p "$STAGE"
for PROD in AppRepairGUI apprepair; do
  SLICES=()
  for A in "${ARCHS[@]}"; do
    TRIPLE="$A-apple-macosx$MIN_OS"
    # Scratch dédié par arch : certains SwiftPM écrasent sinon la sortie d'une triple par l'autre.
    SCR="$BUILD/.scratch-$A"
    swift build -c release --product "$PROD" --triple "$TRIPLE" --scratch-path "$SCR"
    BIN="$(swift build -c release --product "$PROD" --triple "$TRIPLE" --scratch-path "$SCR" --show-bin-path)/$PROD"
    cp "$BIN" "$STAGE/$PROD.$A"
    SLICES+=("$STAGE/$PROD.$A")
  done
  if [[ ${#SLICES[@]} -eq 1 ]]; then cp "${SLICES[0]}" "$STAGE/$PROD"; else lipo -create "${SLICES[@]}" -output "$STAGE/$PROD"; fi
done

echo "==> Icône"
mkdir -p "$BUILD"
swift "$HERE/make_icon.swift" "$BUILD"

echo "==> Assemblage"
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources/bin"
# Le produit SwiftPM s'appelle AppRepairGUI (AppRepair/apprepair collisionnent sur un volume insensible à la casse).
cp "$STAGE/AppRepairGUI" "$APP/Contents/MacOS/AppRepair"
cp "$STAGE/apprepair" "$APP/Contents/Resources/bin/apprepair"
cp "$BUILD/AppIcon.icns" "$APP/Contents/Resources/AppIcon.icns"
cp "$HERE/Info.plist" "$APP/Contents/Info.plist"
plutil -lint "$APP/Contents/Info.plist"
rm -rf "$STAGE"

echo "==> Dépendances"
# Autonomie : seules les bibliothèques du système (frameworks, /usr/lib, runtime Swift de l'OS)
# sont autorisées ; les rpaths vers la toolchain de dev sont retirés (inutiles hors de cette machine).
for B in "$APP/Contents/MacOS/AppRepair" "$APP/Contents/Resources/bin/apprepair"; do
  otool -l "$B" | awk '/LC_RPATH/{getline; getline; print $2}' | grep -E "^/(Library/Developer|Applications/Xcode)" | sort -u | while read -r RP; do
    install_name_tool -delete_rpath "$RP" "$B" 2>/dev/null || true
  done
  echo "Archs $(basename "$B") : $(lipo -archs "$B")"
  BAD=$(otool -arch all -L "$B" | grep -E '^[[:space:]]' | awk '{print $1}' | grep -vE "^(/System/Library/|/usr/lib/)" || true)
  if [ -n "$BAD" ]; then
    echo "ERREUR : dépendance non système dans $(basename "$B") :" >&2; echo "$BAD" >&2; exit 1
  fi
done
echo "OK : uniquement des bibliothèques système (macOS $(/usr/libexec/PlistBuddy -c 'Print :LSMinimumSystemVersion' "$APP/Contents/Info.plist")+)."

echo "==> Signature"
# Sans -v : un certificat auto-signé non approuvé signe quand même, et sa signature reste stable (TCC).
if security find-identity -p codesigning | grep -q "AppRepair Local"; then
  ID="AppRepair Local"
  echo "Identité « AppRepair Local » utilisée."
else
  ID="-"
  echo "AVERTISSEMENT : signature ad-hoc. Les permissions macOS accordées (Gestion des apps, notifications)" >&2
  echo "devront être réaccordées après chaque rebuild. Voir Packaging/README.md pour créer « AppRepair Local »." >&2
fi
codesign --force --deep --sign "$ID" --timestamp=none "$APP/Contents/Resources/bin/apprepair"
codesign --force --deep --sign "$ID" --timestamp=none "$APP"
codesign --verify --deep --strict "$APP"
echo "Signature vérifiée."

if [[ $INSTALL -eq 1 ]]; then
  echo "==> Installation dans ~/Applications"
  DEST="$HOME/Applications/App Repair.app"
  mkdir -p "$HOME/Applications"
  rm -rf "$DEST"
  ditto "$APP" "$DEST"
  /System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister -f "$DEST"
  /System/Library/CoreServices/pbs -update || true
  echo "Installé : $DEST"
fi

if [[ $DMG -eq 1 ]]; then
  echo "==> Image disque"
  hdiutil create -volname "App Repair" -srcfolder "$APP" -ov -format UDZO "$BUILD/AppRepair.dmg"
fi

echo "OK : $APP"
