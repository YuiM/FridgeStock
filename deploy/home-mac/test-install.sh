#!/bin/bash
# install.sh の「入れ替えだけ」を、偽の launchctl と一時フォルダだけで試す（F-049）。
# 本物の launchd・家族用サーバー（8090）・家族の DB には触れない：
# HOME・PATH を一時フォルダに差し替え、launchctl・curl・sleep は記録するだけの偽物にする。
set -euo pipefail

HERE="$(cd "$(dirname "$0")" && pwd)"
TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT

mkdir -p "$TMP/bin" "$TMP/repo/deploy/home-mac" "$TMP/repo/backend/target/release" "$TMP/repo/mobile/build/web"
cp "$HERE/install.sh" "$HERE/backup.sh" "$TMP/repo/deploy/home-mac/"
echo new > "$TMP/repo/backend/target/release/fridgestock-backend"
echo new > "$TMP/repo/mobile/build/web/main.dart.js"

# 偽の launchctl：
# - bootout のあと、$LINGER 回 print されるまで登録が残る（止まりきっていない）。残っている間の bootstrap は 5 で断る
# - 消えたあとも、サーバーの bootstrap を $REFUSE 回断る
cat > "$TMP/bin/launchctl" <<'FAKE'
#!/bin/bash
echo "$*" >> "$STATE/calls"
label="$(basename "${@: -1}" .plist)"
count() { cat "$STATE/$1" 2>/dev/null || echo 0; }
case "$1" in
  bootout) [ "$label" != com.fridgestock.server ] || echo "$LINGER" > "$STATE/linger" ;;
  print)
    n="$(count linger)"
    if [ "$label" = com.fridgestock.server ] && [ "$n" -gt 0 ]; then echo $((n - 1)) > "$STATE/linger"; exit 0; fi
    exit 113 ;;
  bootstrap)
    if [ "$label" = com.fridgestock.server ]; then
      r="$(count refused)"
      if [ "$(count linger)" -gt 0 ] || [ "$r" -lt "$REFUSE" ]; then
        echo $((r + 1)) > "$STATE/refused"
        echo "Bootstrap failed: 5: Input/output error" >&2
        exit 5
      fi
    fi
    touch "$STATE/registered-$label" ;;
  *) echo "知らない操作：$*" >&2; exit 64 ;;
esac
FAKE
printf '#!/bin/bash\n[ -e "$STATE/registered-com.fridgestock.server" ]\n' > "$TMP/bin/curl"
printf '#!/bin/bash\nexit 0\n' > "$TMP/bin/sleep"
chmod +x "$TMP/bin/"*

# 偽物が使われることを、install.sh を動かす前に確かめる
for c in launchctl curl sleep; do
  [ "$(PATH="$TMP/bin:/usr/bin:/bin" /bin/bash -c "command -v $c")" = "$TMP/bin/$c" ] || { echo "偽の $c が使われない"; exit 1; }
done

# run <登録が残る回数> <断る回数>
run() {
  STATE="$TMP/state"
  rm -rf "$STATE" "$TMP/home"; mkdir -p "$STATE" "$TMP/home"
  env -i HOME="$TMP/home" PATH="$TMP/bin:/usr/bin:/bin" STATE="$STATE" LINGER="$1" REFUSE="$2" \
    FRIDGESTOCK_PORT=18090 FRIDGESTOCK_ORIGIN=https://example.test \
    /bin/bash "$TMP/repo/deploy/home-mac/install.sh" --swap-only > "$TMP/out" 2>&1
}
fail() { echo "NG：$*"; cat "$TMP/out" "$TMP/state/calls"; exit 1; }
tries() { grep -c '^bootstrap .*com.fridgestock.server' "$TMP/state/calls" || true; }
registered() { [ -e "$TMP/state/registered-com.fridgestock.server" ] && [ -e "$TMP/state/registered-com.fridgestock.backup" ]; }

run 0 0 || fail "ふつうの入れ替えが失敗した"
registered && [ "$(tries)" = 1 ] || fail "ふつうの入れ替えは1回で登録する"
[ "$(cat "$TMP/home/Library/Application Support/FridgeStock/bin/fridgestock-backend")" = new ] || fail "新しいバイナリが入っていない"

run 7 0 || fail "止まりきるのが遅いと失敗した"
registered && [ "$(tries)" = 1 ] || fail "止まりきるのを待ってから登録する"

run 0 1 || fail "1回目の登録が断られると失敗した（F-049）"
registered && [ "$(tries)" = 2 ] || fail "1回断られたら、もう一度だけ登録する"

if run 0 99; then fail "登録できないのに成功と言った"; fi
[ "$(tries)" = 5 ] || fail "登録は5回でやめる"

# macOS の bash 3.2 は、文字の設定が UTF-8 だと、変数名のすぐ後ろの全角文字まで変数名として読んで止まる（F-056）。
# CI の bash は新しくて再現しないので、書き方で見つける。全角文字の前では ${LOG} のように囲む
if LC_ALL=C grep -nE '\$[A-Za-z_][A-Za-z0-9_]*[^ -~[:space:]]' "$HERE"/*.sh; then
  fail "全角文字のすぐ前の変数は、波かっこで囲む"
fi

echo "OK：install.sh の登録のやり直し"
