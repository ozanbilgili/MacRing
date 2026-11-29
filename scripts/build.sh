#!/bin/bash
# Derler; --install ile ~/Applications'a kurup başlatır.
set -euo pipefail
cd "$(dirname "$0")/.."

xcodegen generate --quiet
LOG=build/xcodebuild.log
mkdir -p build
if ! xcodebuild -project MacRing.xcodeproj -scheme MacRing -configuration Release \
     -derivedDataPath build/DerivedData -destination 'platform=macOS' build >"$LOG" 2>&1; then
  grep -E "error:|warning: .*(MacRing/Sources)" "$LOG" | head -40
  echo "DERLEME BAŞARISIZ — ayrıntı: $LOG"
  exit 1
fi
APP=build/DerivedData/Build/Products/Release/MacRing.app
codesign --verify --strict "$APP"
echo "Derlendi: $APP"

if [ "${1:-}" = "--install" ]; then
  pkill -x MacRing || true
  # Eski süreç tamamen kapanmadan açmak LaunchServices -600 hatası verir.
  for _ in 1 2 3 4 5 6 7 8 9 10; do pgrep -x MacRing >/dev/null || break; sleep 0.2; done
  mkdir -p "$HOME/Applications"
  rm -rf "$HOME/Applications/MacRing.app"
  ditto "$APP" "$HOME/Applications/MacRing.app"
  open "$HOME/Applications/MacRing.app"
  echo "Kuruldu ve başlatıldı: ~/Applications/MacRing.app"
fi
