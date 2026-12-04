---
name: fridgestock-dev-db-cleanup
description: FridgeStock の開発 DB（backend/fridgestock.db）に残った確認用の家族や在庫を、バックアップを取ってから片付ける。「開発 DB の後片付け」「テスト用の家族を消して」などと頼まれたときに使う。
---

# 開発 DB の後片付け

開発 DB は `backend/fridgestock.db`（SQLite）。テーブルは `households`・`device_tokens`（端末トークンのハッシュ）・`items`。

## 1. 今の状態を見る

```bash
cd backend && sqlite3 -readonly -header -column fridgestock.db "
SELECT h.id, h.name, h.invite_code, h.created_at,
  (SELECT COUNT(*) FROM device_tokens d WHERE d.household_id = h.id) AS devices,
  (SELECT COUNT(*) FROM items i WHERE i.household_id = h.id) AS items
FROM households h ORDER BY h.created_at"
```

- **「既存の在庫」（id `legacy`、招待コード `49BA-1588`）は消さない。** 移行で作られた元データの家族
- 一覧をユーザーに見せ、消す家族をユーザーに選んでもらう。他のセッションが作った家族（例: 「Android Test」）や、参加端末が残っている家族（その端末は次に開いたとき、はじめに画面に戻る）は、特にはっきり確認してから消す

## 2. 消し方

### A. API で消す（backend が動いているとき・おすすめ）
`DELETE /api/household` はその家族に参加している端末のトークンが必要。参加端末が 0 台の家族は、招待コードで参加してから消す:

```bash
B=http://localhost:8080
T=$(curl -s -X POST $B/api/households/join -H 'content-type: application/json' \
      -d '{"invite_code":"XXXX-XXXX"}' | python3 -c 'import sys,json;print(json.load(sys.stdin)["token"])')
curl -s -X DELETE $B/api/household -H "authorization: Bearer $T" -w '%{http_code}\n'   # 204
```

招待コードは手順 1 の一覧の `invite_code`。間違えると回数制限の失敗回数に数えられるので、コピーして使う。

### B. SQLite を直接操作する（API が使えないとき）
必ず先にバックアップ:

```bash
mkdir -p ~/Library/Caches/FridgeStock/db-backup
sqlite3 fridgestock.db ".backup '$HOME/Library/Caches/FridgeStock/db-backup/fridgestock-$(date +%Y%m%d-%H%M%S).db'"
sqlite3 -cmd ".timeout 5000" fridgestock.db "
BEGIN;
CREATE TEMP TABLE t AS SELECT id FROM households WHERE id IN ('<id1>', '<id2>') AND id <> 'legacy';
DELETE FROM items WHERE household_id IN (SELECT id FROM t);
DELETE FROM device_tokens WHERE household_id IN (SELECT id FROM t);
DELETE FROM households WHERE id IN (SELECT id FROM t);
COMMIT;"
```

- 名前ではなく id で指定する（同じ名前の家族が複数あることがある）
- backend が動いたままでも消せる（SQLite のロック待ちは `.timeout`）

## 3. 確かめる

- 手順 1 の一覧をもう一度出す
- どの家族にも属さないデータが残っていないか:
  `SELECT COUNT(*) FROM items WHERE household_id NOT IN (SELECT id FROM households);`（`device_tokens` も同様）
- `curl -s http://localhost:8080/health`
- 消した家族・件数・バックアップの場所をユーザーに伝える
