#!/usr/bin/env bash
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
cd "$ROOT/app"
MODE="${1:-debug}"
flutter pub get
case "$MODE" in
  debug) flutter build apk --debug ;;
  release)
    [[ -f android/key.properties ]] || { echo 'Configure android/key.properties and your own keystore before release.' >&2; exit 1; }
    flutter build apk --release ;;
  *) echo 'Usage: scripts/build_android.sh [debug|release]' >&2; exit 2 ;;
esac
