#!/bin/bash
# 家族用の FridgeStock サーバーをこの Mac に常駐させる（launchd のユーザーエージェント）。
#
# - 開発用の backend（8080・backend/fridgestock.db）とは別。ポート 8090、DB は iCloud 外
# - 127.0.0.1 だけで待ち受け、外からは Tailscale（tailscale serve の https）経由でだけ使う
# - 毎日 4 時に DB をバックアップ（14 日分残す）
# - FRIDGESTOCK_ORIGIN を付けると、同じアドレスでブラウザ版（Flutter Web）も配る
#
# 使い方:
#   ./install.sh                                   # 初回・更新（backend を release ビルドして入れ替え）
#   FRIDGESTOCK_ORIGIN=https://<mac>.<tailnet>.ts.net ./install.sh
#                                                  # Tailscale のアドレスが決まったら本番設定（CORS を限定）で
#   ./install.sh --build-only / --swap-only        # ビルドだけ／入れ替えだけ（auto-update.sh が使う）
# 何度実行してもよい。DB とバックアップは消さない。
set -euo pipefail

REPO="$(cd "$(dirname "$0")/../.." && pwd)"
HOME_DIR="$HOME/Library/Application Support/FridgeStock"
LOG_DIR="$HOME/Library/Logs/FridgeStock"
AGENTS="$HOME/Library/LaunchAgents"
PORT="${FRIDGESTOCK_PORT:-8090}"
ORIGIN="${FRIDGESTOCK_ORIGIN:-}"
UID_NUM="$(id -u)"

STEP="${1:-all}"
case "$STEP" in all|--build-only|--swap-only) ;; *) echo "使い方: $0 [--build-only|--swap-only]" >&2; exit 2 ;; esac

if [ "$STEP" != --swap-only ]; then
  echo "==> backend を release ビルド"
  (cd "$REPO/backend" && PATH=/opt/homebrew/opt/rustup/bin:$PATH cargo build --release --quiet)
  if [ -n "$ORIGIN" ]; then
    # ブラウザ版（iPhone などは Safari で開いて「ホーム画面に追加」）を同じアドレスで配る
    echo "==> ブラウザ版をビルド（接続先 ${ORIGIN}）"
    (cd "$REPO/mobile" && flutter build web --release --dart-define=API_BASE_URL="$ORIGIN" >/dev/null)
  fi
fi
[ "$STEP" != --build-only ] || exit 0

mkdir -p "$HOME_DIR/bin" "$HOME_DIR/backups" "$LOG_DIR" "$AGENTS"

# 開発でビルドし直しても家族用は変わらないよう、バイナリをコピーして使う
install -m 755 "$REPO/backend/target/release/fridgestock-backend" "$HOME_DIR/bin/fridgestock-backend"
install -m 755 "$REPO/deploy/home-mac/backup.sh" "$HOME_DIR/bin/backup.sh"

STATIC_XML=""
if [ -n "$ORIGIN" ]; then
  rm -rf "${HOME_DIR:?}/web.new"
  cp -R "$REPO/mobile/build/web" "$HOME_DIR/web.new"
  rm -rf "${HOME_DIR:?}/web" && mv "$HOME_DIR/web.new" "$HOME_DIR/web"
  STATIC_XML="<key>STATIC_DIR</key><string>$HOME_DIR/web</string>"
fi

if [ -n "$ORIGIN" ]; then
  ENV_EXTRA="<key>APP_ENV</key><string>production</string>
      <key>CORS_ALLOWED_ORIGINS</key><string>$ORIGIN</string>"
  echo "==> 本番設定（CORS: ${ORIGIN}）"
else
  ENV_EXTRA=""
  echo "==> CORS は全オリジン許可（Tailscale のアドレスが決まったら FRIDGESTOCK_ORIGIN を付けて再実行）"
fi

cat > "$AGENTS/com.fridgestock.server.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>Label</key><string>com.fridgestock.server</string>
  <key>ProgramArguments</key>
  <array><string>$HOME_DIR/bin/fridgestock-backend</string></array>
  <key>WorkingDirectory</key><string>$HOME_DIR</string>
  <key>EnvironmentVariables</key>
  <dict>
    <key>DATABASE_URL</key><string>sqlite://$HOME_DIR/fridgestock.db</string>
    <key>PORT</key><string>$PORT</string>
    <key>BIND_ADDR</key><string>127.0.0.1</string>
    <key>RUST_LOG</key><string>fridgestock_backend=info,tower_http=warn</string>
    $ENV_EXTRA
    $STATIC_XML
  </dict>
  <key>RunAtLoad</key><true/>
  <key>KeepAlive</key><true/>
  <key>ThrottleInterval</key><integer>10</integer>
  <key>StandardOutPath</key><string>$LOG_DIR/server.log</string>
  <key>StandardErrorPath</key><string>$LOG_DIR/server.log</string>
</dict>
</plist>
PLIST

cat > "$AGENTS/com.fridgestock.backup.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>Label</key><string>com.fridgestock.backup</string>
  <key>ProgramArguments</key>
  <array><string>$HOME_DIR/bin/backup.sh</string></array>
  <key>StartCalendarInterval</key>
  <dict><key>Hour</key><integer>4</integer><key>Minute</key><integer>0</integer></dict>
  <key>StandardOutPath</key><string>$LOG_DIR/backup.log</string>
  <key>StandardErrorPath</key><string>$LOG_DIR/backup.log</string>
</dict>
</plist>
PLIST

# launchd に登録し直す。bootout はサーバーが止まりきる前に返ることがあり、その間の登録は
# 「Bootstrap failed: 5」で断られる（F-049）。登録が消えるのを待ち、断られても間を空けてやり直す
register() {
  local label="$1"
  launchctl bootout "gui/$UID_NUM/$label" 2>/dev/null || true
  for _ in $(seq 1 60); do
    launchctl print "gui/$UID_NUM/$label" >/dev/null 2>&1 || break
    sleep 0.5
  done
  for _ in 1 2 3 4 5; do
    launchctl bootstrap "gui/$UID_NUM" "$AGENTS/$label.plist" && return 0
    sleep 2
  done
  echo "launchd に登録できません（${label}）" >&2
  return 1
}
register com.fridgestock.server
register com.fridgestock.backup

echo "==> 起動を確認"
for _ in $(seq 1 20); do
  if curl -fsS "http://127.0.0.1:$PORT/health" >/dev/null 2>&1; then
    echo "OK: http://127.0.0.1:$PORT （ログ: $LOG_DIR/server.log）"
    if [ "$STEP" = all ]; then
      # 手で入れ直したので、自動の反映が残した「途中」「失敗」の印を消す（残すと、次の自動の反映が古い版へ戻してしまう）
      rm -f "$HOME_DIR/updating" "$HOME_DIR/failed-sha"
      # 手で入れたときも、入っている版を auto-update.sh に伝える（コミットしていない変更があれば「不明」にする）
      if [ -z "$(git -C "$REPO" status --porcelain)" ]; then git -C "$REPO" rev-parse HEAD > "$HOME_DIR/deployed-sha"
      else rm -f "$HOME_DIR/deployed-sha"; fi
    fi
    exit 0
  fi
  sleep 0.5
done
echo "起動していません。$LOG_DIR/server.log を見てください" >&2
tail -20 "$LOG_DIR/server.log" >&2 || true
exit 1
