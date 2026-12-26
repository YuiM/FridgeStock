#!/bin/bash
# 家族用サーバーを main の最新にする（毎日の改善から、マージのあとに呼ぶ。2026-12-26 ユーザー決定）。
#
# 控えを取る → install.sh で入れ替える → 動きを確かめる → だめなら前の版に戻す、までを1回で行う。
# DB のファイルは入れ替えない・戻さない（戻すと、その間に家族が入れた在庫が消えるため）。
# そのため、DB の形を変える変更（backend/migrations）があるときは反映せずに止まり、人が決める。
#
# 終了コード：0 反映した・反映するものがない／10 人の判断が要る（何も変えていない）
#            20 失敗したので前の版に戻した／30 前の版にも戻せなかった（すぐ人が見る）
#
# 出力に Tailscale のアドレスを出さない（レポートや公開リポジトリに写るのを防ぐ）。詳しくはログを見る。
set -uo pipefail

REPO="$(cd "$(dirname "$0")/../.." && pwd)"
HOME_DIR="$HOME/Library/Application Support/FridgeStock"
LOG_DIR="$HOME/Library/Logs/FridgeStock"
LOG="$LOG_DIR/auto-update.log"
PLIST="$HOME/Library/LaunchAgents/com.fridgestock.server.plist"
LABEL="com.fridgestock.server"
DOMAIN="gui/$(id -u)"
SHA_FILE="$HOME_DIR/deployed-sha"   # いま入っている版（コミットの SHA）
FAILED_FILE="$HOME_DIR/failed-sha"   # 反映に失敗した版（同じ版は、くり返し試さない）
PREV="$HOME_DIR/previous"           # 1つ前の版（戻す用）
DB="$HOME_DIR/fridgestock.db"

say() { echo "$*"; echo "$(date '+%F %T') $*" >> "$LOG"; }
need_human() { say "反映していません：$*"; exit 10; }

mkdir -p "$LOG_DIR"
[ -f "$PLIST" ] && [ -f "$DB" ] || need_human "家族用サーバーがまだ入っていない（最初は install.sh を手で実行する）"

LOCK="$HOME_DIR/auto-update.lock"
mkdir "$LOCK" 2>/dev/null || need_human "ほかの反映が動いているか、途中で止まっている（$LOCK）"
trap 'rmdir "$LOCK"' EXIT

env_of() { /usr/libexec/PlistBuddy -c "Print :EnvironmentVariables:$1" "$PLIST" 2>/dev/null; }
PORT="$(env_of PORT)"
ORIGIN="$(env_of CORS_ALLOWED_ORIGINS)"
[ -n "$PORT" ] && [ -n "$ORIGIN" ] || need_human "今の設定（ポート・アドレス）が読めない"
URL="http://127.0.0.1:$PORT"

# --- 反映してよい状態か ---
cd "$REPO" || need_human "リポジトリが開けない"
git fetch -q origin main || need_human "GitHub から最新を取れない"
[ -z "$(git status --porcelain)" ] || need_human "作業フォルダに途中の変更がある"
[ "$(git branch --show-current)" = main ] || need_human "main ではないブランチになっている"
HEAD_SHA="$(git rev-parse HEAD)"
[ "$HEAD_SHA" = "$(git rev-parse origin/main)" ] || need_human "手元の main が最新ではない"

OLD_SHA="$(cat "$SHA_FILE" 2>/dev/null)"
git cat-file -e "$OLD_SHA^{commit}" 2>/dev/null || need_human "いま入っている版が分からない（$SHA_FILE）"
git merge-base --is-ancestor "$OLD_SHA" "$HEAD_SHA" || need_human "いま入っている版が main の履歴にない"

if git diff --quiet "$OLD_SHA" "$HEAD_SHA" -- backend/src backend/Cargo.toml backend/Cargo.lock backend/migrations mobile deploy/home-mac/install.sh ':!mobile/test' ':!mobile/integration_test' ':!*.md'; then
  say "反映するものはない（${OLD_SHA:0:7} のまま）"
  exit 0
fi
git diff --quiet "$OLD_SHA" "$HEAD_SHA" -- backend/migrations ||
  need_human "DB の形を変える変更が入っている（backend/migrations）"

[ "$(cat "$FAILED_FILE" 2>/dev/null)" != "$HEAD_SHA" ] ||
  need_human "この版は前に反映に失敗している（$FAILED_FILE。直した版を main に入れるか、このファイルを消す）"

CI="$(gh api "repos/{owner}/{repo}/commits/$HEAD_SHA/check-runs" \
  --jq '[.check_runs[].conclusion] | if length == 0 then "none" elif all(. == "success" or . == "skipped" or . == "neutral") then "ok" else "ng" end' 2>/dev/null)"
[ "$CI" = ok ] || need_human "main の CI がまだ合格していない（${CI:-確かめられない}）"

healthy() {
  local i
  for i in $(seq 1 20); do
    curl -fsS -m 5 "$URL/health" >/dev/null 2>&1 && return 0
    sleep 0.5
  done
  return 1
}
households() { /usr/bin/sqlite3 -cmd ".timeout 10000" "file:$DB?mode=ro" "select count(*) from households"; }

healthy || need_human "反映の前から、家族用サーバーが動いていない"
BEFORE="$(households)" || need_human "家族の数を数えられない"

# --- 控え ---
"$(dirname "$0")/backup.sh" >> "$LOG" 2>&1 || need_human "DB の控えが取れない"
rm -rf "$PREV" && mkdir -p "$PREV" &&
  cp -Rp "$HOME_DIR/bin" "$PREV/bin" && cp -Rp "$HOME_DIR/web" "$PREV/web" && cp -p "$PLIST" "$PREV/server.plist" ||
  need_human "前の版の控えが取れない"

rollback() {
  say "失敗：$*。前の版（${OLD_SHA:0:7}）に戻します"
  local ok=1
  echo "$HEAD_SHA" > "$FAILED_FILE"
  rm -rf "$HOME_DIR/bin" "$HOME_DIR/web"
  cp -Rp "$PREV/bin" "$HOME_DIR/bin" && cp -Rp "$PREV/web" "$HOME_DIR/web" && cp -p "$PREV/server.plist" "$PLIST" || ok=0
  launchctl bootout "$DOMAIN/$LABEL" >> "$LOG" 2>&1
  launchctl bootstrap "$DOMAIN" "$PLIST" >> "$LOG" 2>&1 || { sleep 2; launchctl bootstrap "$DOMAIN" "$PLIST" >> "$LOG" 2>&1; }
  if [ $ok = 1 ] && healthy; then say "前の版に戻しました"; exit 20; fi
  say "前の版に戻せませんでした。すぐに見てください（$LOG）"
  exit 30
}

# --- 入れ替えて確かめる ---
FRIDGESTOCK_PORT="$PORT" FRIDGESTOCK_ORIGIN="$ORIGIN" "$REPO/deploy/home-mac/install.sh" >> "$LOG" 2>&1 || rollback "install.sh が失敗した"
healthy || rollback "サーバーが起動しない"
cmp -s <(curl -fsS -m 20 "$URL/main.dart.js") "$REPO/mobile/build/web/main.dart.js" || rollback "配っている画面が、作った物と違う"
[ "$(curl -s -m 5 -o /dev/null -w '%{http_code}' "$URL/api/items")" = 401 ] || rollback "参加していない人の在庫の取得が断られない"
[ "$(/usr/bin/sqlite3 -cmd '.timeout 10000' "file:$DB?mode=ro" 'pragma quick_check')" = ok ] || rollback "DB が読めない"
AFTER="$(households)"
[ "${AFTER:-0}" -ge "$BEFORE" ] || rollback "家族の数が減った（$BEFORE → ${AFTER:-0}）"

echo "$HEAD_SHA" > "$SHA_FILE"
rm -f "$FAILED_FILE"
say "反映しました：${OLD_SHA:0:7} → ${HEAD_SHA:0:7}"
