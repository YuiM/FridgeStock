#!/bin/bash
# 家族に配る Android アプリ（APK）を作る。接続先は Tailscale の https アドレス。
#   FRIDGESTOCK_URL=https://<mac>.<tailnet>.ts.net ./build-android.sh
set -euo pipefail
: "${FRIDGESTOCK_URL:?FRIDGESTOCK_URL=https://<mac>.<tailnet>.ts.net を指定してください}"
case "$FRIDGESTOCK_URL" in https://*) ;; *) echo "https の URL を指定してください（release ビルドは http に繋がりません）" >&2; exit 1;; esac
REPO="$(cd "$(dirname "$0")/../.." && pwd)"
export JAVA_HOME="${JAVA_HOME:-/opt/homebrew/opt/openjdk@21/libexec/openjdk.jdk/Contents/Home}"
cd "$REPO/mobile"
flutter build apk --release --dart-define=API_BASE_URL="${FRIDGESTOCK_URL%/}"
OUT="$HOME/Library/Application Support/FridgeStock/FridgeStock.apk"
cp build/app/outputs/flutter-apk/app-release.apk "$OUT"
echo "OK: $OUT"
