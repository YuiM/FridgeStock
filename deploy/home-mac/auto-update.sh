#!/bin/bash
# 家族用サーバーを main の最新にする（毎日の改善から、マージのあとに呼ぶ。2026-12-26 ユーザー決定）。
#
# 専用の写しでビルド → 控えを取る → 入れ替える → 動きを確かめる → だめなら前の版に戻す、までを1回で行う。
# - ビルドは ~/Library/Caches/FridgeStock/deploy-src（main だけを取り出した写し）で行う。
#   ほかのセッションが使う作業フォルダの途中の変更が、家族に届かないようにするため
# - DB のファイルは入れ替えない・戻さない（戻すと、その間に家族が入れた在庫が消えるため）。
#   そのため、DB の形を変える変更（backend/migrations）があるときは反映せずに止まり、人が決める
#
# 終了コード：0 反映した・反映するものがない／10 反映していない（動いているサーバーには触っていない）
#            20 失敗したので前の版に戻した／30 前の版にも戻せなかった（すぐ人が見る）
#
# 出力に Tailscale のアドレスを出さない（レポートや公開リポジトリに写るのを防ぐ）。詳しくはログを見る。
set -uo pipefail

REPO="$(cd "$(dirname "$0")/../.." && pwd)"
HOME_DIR="${HOME:?}/Library/Application Support/FridgeStock"
LOG_DIR="$HOME/Library/Logs/FridgeStock"
LOG="$LOG_DIR/auto-update.log"
SRC="$HOME/Library/Caches/FridgeStock/deploy-src"
PLIST="$HOME/Library/LaunchAgents/com.fridgestock.server.plist"
LABEL="com.fridgestock.server"
DOMAIN="gui/$(id -u)"
SHA_FILE="$HOME_DIR/deployed-sha"    # いま入っている版（コミットの SHA）
FAILED_FILE="$HOME_DIR/failed-sha"   # 反映に失敗した版（同じ中身は、くり返し試さない）
UPDATING="$HOME_DIR/updating"        # 入れ替えの途中の印（残っていたら、途中で止まった）
PREV="$HOME_DIR/previous"            # 1つ前の版（戻す用）
LOCK="$HOME_DIR/auto-update.lock"
DB="$HOME_DIR/fridgestock.db"
# 家族に届くもの。ここが変わっていなければ反映しない
PATHS=(backend/src backend/Cargo.toml backend/Cargo.lock backend/migrations mobile
  deploy/home-mac/install.sh deploy/home-mac/backup.sh
  ':!mobile/test' ':!mobile/integration_test' ':!*.md')

say() { echo "$*"; echo "$(date '+%F %T') $*" >> "$LOG"; }
stop_here() { say "反映していません：$*"; exit 10; }

mkdir -p "$LOG_DIR" "$(dirname "$SRC")"
[ -f "$PLIST" ] && [ -f "$DB" ] || stop_here "家族用サーバーがまだ入っていない（最初は install.sh を手で実行する）"

# 前の回が強制終了でロックを残したときは、その番号のプロセスがいないことを確かめて引き継ぐ
if ! mkdir "$LOCK" 2>/dev/null; then
  OWNER="$(cat "$LOCK/pid" 2>/dev/null)"
  [ -n "$OWNER" ] || stop_here "ほかの反映が始まったところか、止まっている（${LOCK}）"
  kill -0 "$OWNER" 2>/dev/null && stop_here "ほかの反映が動いている"
fi
echo $$ > "$LOCK/pid"
trap 'rm -f "$LOCK/pid"; rmdir "$LOCK"' EXIT
# 途中で止められたら、動いている子（ビルド）が終わるのを待ってから終える（bash は子の終了後に trap を動かす）
trap 'stop_here "途中で止められた"' INT TERM HUP

env_of() { /usr/libexec/PlistBuddy -c "Print :EnvironmentVariables:$1" "$2" 2>/dev/null; }
healthy() {
  local i
  for i in $(seq 1 20); do
    curl -fsS -m 5 "$URL/health" >/dev/null 2>&1 && return 0
    sleep 0.5
  done
  return 1
}
listener() { /usr/sbin/lsof -nP -tiTCP:"$PORT" -sTCP:LISTEN 2>/dev/null | head -1; }
# 前のプロセスが答え続けていると、入れ替えた版が起動していなくても /health は通る。
# $1（前のプロセスの番号。空なら動いていなかった）とは別のプロセスになるまで待つ
replaced() {
  local i now
  for i in $(seq 1 20); do
    now="$(listener)"
    [ -n "$now" ] && [ "$now" != "$1" ] && return 0
    sleep 0.5
  done
  return 1
}
households() { /usr/bin/sqlite3 -cmd ".timeout 10000" "file:$DB?mode=ro" "select count(*) from households"; }

# 前の版に戻す。控えのコピーが終わってから入れ替えるので、コピーに失敗しても今あるものは消えない
rollback() {
  say "$*。前の版に戻します"
  local bad_pid; bad_pid="$(listener)"
  if rm -rf "${HOME_DIR:?}/bin.new" "${HOME_DIR:?}/web.new" &&
    cp -Rp "$PREV/bin" "$HOME_DIR/bin.new" && cp -Rp "$PREV/web" "$HOME_DIR/web.new"; then
    rm -rf "${HOME_DIR:?}/bin" "${HOME_DIR:?}/web"
    if mv "$HOME_DIR/bin.new" "$HOME_DIR/bin" && mv "$HOME_DIR/web.new" "$HOME_DIR/web" && cp -p "$PREV/server.plist" "$PLIST"; then
      launchctl bootout "$DOMAIN/$LABEL" >> "$LOG" 2>&1
      local i
      for i in 1 2 3 4 5; do
        launchctl bootstrap "$DOMAIN" "$PLIST" >> "$LOG" 2>&1 && break
        sleep 2
      done
      if replaced "$bad_pid" && healthy; then
        rm -f "$UPDATING"
        say "前の版に戻しました"
        exit 20
      fi
    fi
  fi
  say "前の版に戻せませんでした。すぐに見てください（${LOG}）"
  exit 30
}

# --- 前の回が入れ替えの途中で止まっていたら、まず前の版に戻す（控えは作り直さない） ---
if [ -e "$UPDATING" ]; then
  PORT="$(env_of PORT "$PREV/server.plist")"
  URL="http://127.0.0.1:$PORT"
  trap '' INT TERM HUP
  rollback "前の回が、入れ替えの途中で止まっていた"
fi

PORT="$(env_of PORT "$PLIST")"
ORIGIN="$(env_of CORS_ALLOWED_ORIGINS "$PLIST")"
[ -n "$PORT" ] && [ -n "$ORIGIN" ] || stop_here "今の設定（ポート・アドレス）が読めない"
URL="http://127.0.0.1:$PORT"

# --- main の最新を、専用の写しに取り出す ---
if [ ! -d "$SRC/.git" ]; then
  git clone -q "$(git -C "$REPO" remote get-url origin)" "$SRC" >> "$LOG" 2>&1 || stop_here "GitHub から写しを作れない（${SRC}）"
fi
cd "$SRC" || stop_here "写しが開けない"
git fetch -q origin main >> "$LOG" 2>&1 || stop_here "GitHub から最新を取れない"
git checkout -q -f --detach origin/main >> "$LOG" 2>&1 && git clean -fdq >> "$LOG" 2>&1 || stop_here "写しを最新にできない"
HEAD_SHA="$(git rev-parse HEAD)"

# --- 反映してよい版か ---
OLD_SHA="$(cat "$SHA_FILE" 2>/dev/null)"
git cat-file -e "$OLD_SHA^{commit}" 2>/dev/null || stop_here "いま入っている版が分からない（${SHA_FILE}）"
git merge-base --is-ancestor "$OLD_SHA" "$HEAD_SHA" || stop_here "いま入っている版が main の履歴にない"
if git diff --quiet "$OLD_SHA" "$HEAD_SHA" -- "${PATHS[@]}"; then
  say "反映するものはない（${OLD_SHA:0:7} のまま）"
  exit 0
fi
git diff --quiet "$OLD_SHA" "$HEAD_SHA" -- backend/migrations ||
  stop_here "DB の形を変える変更が入っている（backend/migrations）"
FAILED_SHA="$(cat "$FAILED_FILE" 2>/dev/null)"
if [ -n "$FAILED_SHA" ] && git diff --quiet "$FAILED_SHA" "$HEAD_SHA" -- "${PATHS[@]}" 2>/dev/null; then
  stop_here "この中身は前に反映に失敗している（${FAILED_FILE}。直した版を main に入れるか、このファイルを消す）"
fi
CI="$(gh api "repos/{owner}/{repo}/commits/$HEAD_SHA/check-runs" \
  --jq '[.check_runs[].conclusion] | if length == 0 then "none" elif all(. == "success" or . == "skipped" or . == "neutral") then "ok" else "ng" end' 2>/dev/null)"
[ "$CI" = ok ] || stop_here "main の CI がまだ合格していない（${CI:-確かめられない}）"

# --- ビルド（動いているサーバーには触らない） ---
FRIDGESTOCK_PORT="$PORT" FRIDGESTOCK_ORIGIN="$ORIGIN" deploy/home-mac/install.sh --build-only >> "$LOG" 2>&1 ||
  stop_here "ビルドできない（${LOG}）"
[ "$(git rev-parse HEAD)" = "$HEAD_SHA" ] && git diff --quiet HEAD -- backend/migrations backend/src mobile/lib ||
  stop_here "ビルドの間に写しの中身が変わった"

# --- 控え ---
healthy || stop_here "反映の前から、家族用サーバーが動いていない"
OLD_PID="$(listener)"; [ -n "$OLD_PID" ] || stop_here "動いているサーバーのプロセスが分からない"
BEFORE="$(households)" || stop_here "家族の数を数えられない"
deploy/home-mac/backup.sh >> "$LOG" 2>&1 || stop_here "DB の控えが取れない"
rm -rf "${HOME_DIR:?}/previous" && mkdir -p "$PREV" &&
  cp -Rp "$HOME_DIR/bin" "$PREV/bin" && cp -Rp "$HOME_DIR/web" "$PREV/web" && cp -p "$PLIST" "$PREV/server.plist" ||
  stop_here "前の版の控えが取れない"

# --- 入れ替えて確かめる（数秒。途中で止められないようにする） ---
trap '' INT TERM HUP
date '+%F %T' > "$UPDATING" || stop_here "入れ替えの印を置けない"
failed() { echo "$HEAD_SHA" > "$FAILED_FILE"; rollback "失敗：$*"; }
FRIDGESTOCK_PORT="$PORT" FRIDGESTOCK_ORIGIN="$ORIGIN" deploy/home-mac/install.sh --swap-only >> "$LOG" 2>&1 || failed "入れ替えられない・起動しない"
replaced "$OLD_PID" && healthy || failed "新しいサーバーが起動しない"
cmp -s <(curl -fsS -m 20 "$URL/main.dart.js") mobile/build/web/main.dart.js || failed "配っている画面が、作った物と違う"
[ "$(curl -s -m 5 -o /dev/null -w '%{http_code}' "$URL/api/items")" = 401 ] || failed "参加していない人の在庫の取得が断られない"
[ "$(/usr/bin/sqlite3 -cmd '.timeout 10000' "file:$DB?mode=ro" 'pragma quick_check')" = ok ] || failed "DB が読めない"
AFTER="$(households)"
[ "${AFTER:-0}" -ge "$BEFORE" ] || failed "家族の数が減った（$BEFORE → ${AFTER:-0}）"

echo "$HEAD_SHA" > "$SHA_FILE"
rm -f "$FAILED_FILE" "$UPDATING"
say "反映しました：${OLD_SHA:0:7} → ${HEAD_SHA:0:7}"
