#!/bin/bash
# 家族用 DB を毎日バックアップする（launchd から呼ばれる）。14 日より古いものは消す。
set -euo pipefail
HOME_DIR="$HOME/Library/Application Support/FridgeStock"
DB="$HOME_DIR/fridgestock.db"
DEST="$HOME_DIR/backups"
mkdir -p "$DEST"
[ -f "$DB" ] || { echo "$(date '+%F %T') DB がありません: $DB"; exit 0; }
OUT="$DEST/fridgestock-$(date +%Y%m%d-%H%M%S).db"
# 動いている最中でも一貫したコピーが取れる .backup を使う
/usr/bin/sqlite3 -cmd ".timeout 10000" "$DB" ".backup '$OUT'"
/usr/bin/sqlite3 "$OUT" "PRAGMA integrity_check;" | grep -qx ok
find "$DEST" -name 'fridgestock-*.db' -mtime +14 -delete
echo "$(date '+%F %T') OK $OUT"
