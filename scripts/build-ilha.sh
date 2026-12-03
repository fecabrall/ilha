#!/usr/bin/env bash
# Compila a Ilha (fork do Atoll) com assinatura local (ad-hoc) e instala em /Applications/Ilha.app.
set -euo pipefail
cd "$(dirname "$0")/.."
export DEVELOPER_DIR="${DEVELOPER_DIR:-/Applications/Xcode.app/Contents/Developer}"
LOG="${LOG:-$HOME/Documents/90_Sistema/ilha2_build.log}"
xcodebuild -project DynamicIsland.xcodeproj -scheme DynamicIsland -configuration Release \
  -derivedDataPath build \
  CODE_SIGN_IDENTITY="-" CODE_SIGN_STYLE=Manual DEVELOPMENT_TEAM="" PROVISIONING_PROFILE_SPECIFIER="" \
  -skipMacroValidation -skipPackagePluginValidation build > "$LOG" 2>&1 || { tail -40 "$LOG"; echo "exit=1" >> "$LOG"; exit 1; }
APP="build/Build/Products/Release/Ilha.app"
DEST="/Applications/Ilha.app"

if [[ -e "$DEST" ]]; then
  EXISTING_ID=$(/usr/libexec/PlistBuddy -c 'Print :CFBundleIdentifier' "$DEST/Contents/Info.plist" 2>/dev/null || true)
  if [[ "$EXISTING_ID" != "dev.fecabrall.ilha2" ]]; then
    echo "Recusa substituir um app diferente em $DEST (id: ${EXISTING_ID:-desconhecido})." >&2
    exit 1
  fi
  BACKUP="/Applications/Ilha.backup-$(date +%Y%m%d-%H%M%S).app"
  mv "$DEST" "$BACKUP"
  echo "Backup recuperável: $BACKUP"
fi

pkill -x Ilha 2>/dev/null || true
ditto "$APP" "$DEST"
codesign --force --deep --sign - "$DEST"
echo "exit=0" >> "$LOG"; echo "OK: $DEST"
open -g "$DEST"
