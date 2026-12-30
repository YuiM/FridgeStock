#!/bin/bash
# auto-update.sh のテスト（この Mac で手で流す。1分以内）。
# 仮の HOME・偽の launchctl / gh / install.sh / サーバーで動かすので、本物の家族用サーバーと DB には触れない。
set -uo pipefail
SRC="$(cd "$(dirname "$0")" && pwd)"
T="$(mktemp -d)" && [ -d "$T" ] || exit 1
export HOME="$T/home" FAKE_PORT="${FAKE_PORT:-18090}" GIT_CONFIG_GLOBAL=/dev/null
export GIT_AUTHOR_NAME=t GIT_AUTHOR_EMAIL=t@example.invalid GIT_COMMITTER_NAME=t GIT_COMMITTER_EMAIL=t@example.invalid
H="$HOME/Library/Application Support/FridgeStock"
R="$T/repo"
PIDF="$T/pid"; export PIDF
stop() { [ -f "$PIDF" ] && kill -9 "$(cat "$PIDF")" 2>/dev/null; rm -f "$PIDF"; }
trap 'stop; rm -rf "${T:?}"' EXIT
curl -s -m 2 -o /dev/null "http://127.0.0.1:$FAKE_PORT/" && { echo "ポート $FAKE_PORT が使われている"; exit 1; }

mkdir -p "$T/stub" "$HOME/Library/LaunchAgents" "$H/bin" "$H/web"
cat > "$T/stub/launchctl" <<'S'
#!/bin/bash
# bootout で止め、bootstrap で起動する
# FAKE_STUCK を付けると、前のプロセスが止まらない（新しい版はポートを取れない）
[ -n "${FAKE_STUCK:-}" ] && exit 0
[ -f "$PIDF" ] && kill -9 "$(cat "$PIDF")" 2>/dev/null && sleep 0.3
rm -f "$PIDF"
if [ "$1" = bootstrap ]; then
  nohup "$HOME/Library/Application Support/FridgeStock/bin/fridgestock-backend" >/dev/null 2>&1 &
  echo $! > "$PIDF"
fi
exit 0
S
printf '#!/bin/bash\necho "${FAKE_CI:-ok}"\n' > "$T/stub/gh"
chmod +x "$T/stub/"*
export PATH="$T/stub:$PATH"

git init -q --bare -b main "$T/origin.git" || exit 1
git clone -q "$T/origin.git" "$R" 2>/dev/null || exit 1
cd "$R" || exit 1   # ここで止めないと、今いる本物のリポジトリで続けてしまう
git checkout -q -b main
mkdir -p deploy/home-mac backend/src backend/migrations mobile/lib
cp "$SRC/auto-update.sh" "$SRC/backup.sh" deploy/home-mac/
printf 'mobile/build\n' > .gitignore
echo ok > backend/src/mode; echo 'create table a(x);' > backend/migrations/0001.sql; echo v1 > mobile/lib/app
cat > deploy/home-mac/install.sh <<'S'
#!/bin/bash
# 偽の install.sh：backend/src/mode の動きをするサーバーと、mobile/lib/app の画面を入れる
set -euo pipefail
R="$(cd "$(dirname "$0")/../.." && pwd)"; H="$HOME/Library/Application Support/FridgeStock"
MODE="$(cat "$R/backend/src/mode")"
if [ "${1:-}" != --swap-only ]; then
  [ "$MODE" != buildfail ] || exit 1
  mkdir -p "$R/mobile/build/web"; cp "$R/mobile/lib/app" "$R/mobile/build/web/main.dart.js"
fi
[ "${1:-}" != --build-only ] || exit 0
cat > "$H/bin/fridgestock-backend" <<P
#!/usr/bin/env python3
import http.server, os, sys
mode = "$MODE"
if mode == "dead": sys.exit(1)
class S(http.server.BaseHTTPRequestHandler):
    def do_GET(self):
        code, body = 404, b""
        if self.path == "/health": code, body = 200, b"ok"
        elif self.path == "/api/items": code = 200 if mode == "open" else 401
        elif self.path == "/main.dart.js": code, body = 200, open(os.path.expanduser("~/Library/Application Support/FridgeStock/web/main.dart.js"), "rb").read()
        self.send_response(code); self.end_headers(); self.wfile.write(body)
    def log_message(self, *a): pass
http.server.HTTPServer(("127.0.0.1", $FAKE_PORT), S).serve_forever()
P
chmod +x "$H/bin/fridgestock-backend"
rm -rf "${H:?}/web"; cp -R "$R/mobile/build/web" "$H/web"
echo "接続先 $FRIDGESTOCK_ORIGIN"
launchctl bootout x; launchctl bootstrap x
S
chmod +x deploy/home-mac/*.sh
commit() { [ "$(pwd -P)" = "$(cd "$R" && pwd -P)" ] || exit 1; git add -A && git commit -qm "$1" && git push -q origin main; }
commit first

/usr/bin/sqlite3 "$H/fridgestock.db" 'create table households(id); insert into households values(1);'
/usr/libexec/PlistBuddy -c "Add :EnvironmentVariables dict" -c "Add :EnvironmentVariables:PORT string $FAKE_PORT" \
  -c "Add :EnvironmentVariables:CORS_ALLOWED_ORIGINS string https://secret.example.invalid" \
  "$HOME/Library/LaunchAgents/com.fridgestock.server.plist" >/dev/null
FRIDGESTOCK_ORIGIN=x deploy/home-mac/install.sh >/dev/null
sleep 1
git rev-parse HEAD > "$H/deployed-sha"

FAIL=0
# check <名前> <期待する終了コード> <期待する画面> <期待する文>
check() {
  local out code page
  out="$(deploy/home-mac/auto-update.sh 2>&1)"; code=$?
  page="$(curl -s -m 5 "http://127.0.0.1:$FAKE_PORT/main.dart.js")"
  if [ "$code" = "$2" ] && [ "$page" = "$3" ] && [[ "$out" == *"$4"* ]] && [[ "$out" != *secret.example* ]] && [ ! -d "$H/auto-update.lock" ]; then
    echo "○ $1"
  else
    echo "× ${1}（終了コード ${code}・画面 ${page}）：$out"; FAIL=1
  fi
}

check "変わっていなければ何もしない" 0 v1 "反映するものはない"
echo memo > README.md; commit docs
check "文書だけの変更では何もしない" 0 v1 "反映するものはない"
echo v2 > mobile/lib/app; commit v2
FAKE_CI=ng check "CI が合格していなければ反映しない" 10 v1 "CI がまだ"
echo x > dirty; git checkout -q -b other
check "作業フォルダの途中の変更やブランチに関係なく、main を反映する" 0 v2 "反映しました"
[ -e "$HOME/Library/Caches/FridgeStock/deploy-src/dirty" ] && { echo "× 途中の変更が写しに入った"; FAIL=1; }
rm dirty; git checkout -q main
[ "$(cat "$H/deployed-sha")" = "$(git rev-parse HEAD)" ] || { echo "× 入っている版の記録"; FAIL=1; }
ls "$H/backups/"*.db >/dev/null 2>&1 || { echo "× DB の控え"; FAIL=1; }
GOOD="$(git rev-parse HEAD)"
PID0="$(cat "$PIDF")"
echo buildfail > backend/src/mode; commit buildfail
check "ビルドに失敗したら、動いているサーバーに触らない" 10 v2 "ビルドできない"
[ "$(cat "$PIDF")" = "$PID0" ] || { echo "× ビルドの失敗でサーバーを入れ直した"; FAIL=1; }
for m in dead open; do
  echo $m > backend/src/mode; echo "bad-$m" > mobile/lib/app; commit "$m"
  check "失敗したら前の版に戻す（${m}）" 20 v2 "前の版に戻しました"
  echo "$m" >> README.md; commit "docs-$m"
  check "失敗した中身は、文書のコミットのあともくり返し試さない（${m}）" 10 v2 "前に反映に失敗"
done
[ "$(cat "$H/deployed-sha")" = "$GOOD" ] || { echo "× 失敗したときに版の記録が変わった"; FAIL=1; }
echo ok > backend/src/mode; echo stuck > mobile/lib/app; commit stuck
FAKE_STUCK=1 check "前のプロセスが答え続けていたら、反映したことにも戻したことにもしない" 30 v2 "戻せませんでした"
check "戻せなかったあとは、次の回がまず前の版に戻す" 20 v2 "途中で止まっていた"
echo ok > backend/src/mode; echo v3 > mobile/lib/app; commit v3
check "直した版は反映する" 0 v3 "反映しました"
# 入れ替えの途中で強制終了した状態：起動しない版が bin にあり、サーバーは止まり、印とロックが残っている
GOOD_BIN="$(cksum < "$H/bin/fridgestock-backend")"
rm -rf "${H:?}/previous"; mkdir "$H/previous"; cp -Rp "$H/bin" "$H/web" "$H/previous/"; cp "$HOME/Library/LaunchAgents/com.fridgestock.server.plist" "$H/previous/server.plist"
printf '#!/bin/bash\nexit 1\n' > "$H/bin/fridgestock-backend"; stop; echo x > "$H/updating"
mkdir "$H/auto-update.lock"; echo 999999 > "$H/auto-update.lock/pid"
check "途中で止まった入れ替えは、次の回が前の版に戻す" 20 v3 "途中で止まっていた"
[ "$(cksum < "$H/bin/fridgestock-backend")" = "$GOOD_BIN" ] && [ ! -e "$H/updating" ] || { echo "× 途中で止まったあとの戻し"; FAIL=1; }
echo '# x' >> deploy/home-mac/backup.sh; commit backup
check "控えのスクリプトの変更も反映する" 0 v3 "反映しました"
mkdir "$H/auto-update.lock"; echo $$ > "$H/auto-update.lock/pid"
[[ "$(deploy/home-mac/auto-update.sh)" == *"動いている"* ]] && echo "○ 動いている反映があれば、重ねて始めない" || { echo "× 二重の反映"; FAIL=1; }
rm -f "$H/auto-update.lock/pid"; rmdir "$H/auto-update.lock"
echo 'alter table a add y;' > backend/migrations/0002.sql; echo v4 > mobile/lib/app; commit db
check "DB の形を変える変更は反映しない" 10 v3 "DB の形"
stop; sleep 0.5
rm backend/migrations/0002.sql; commit nodb
check "動いていないサーバーには反映しない" 10 "" "動いていない"
[ $FAIL = 0 ] && echo "すべて合格" || echo "失敗あり"
exit $FAIL
