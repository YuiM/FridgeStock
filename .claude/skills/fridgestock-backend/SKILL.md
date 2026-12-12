---
name: fridgestock-backend
description: FridgeStock の backend（Rust + axum + SQLite、localhost:8080）を起動・再起動し、動いているか確かめる。作業の再開時、アプリやテストが「サーバーに接続できません」になったとき、backend のコードを変えて動作を確かめたいときに使う。
---

# FridgeStock backend の起動・再起動

backend は `backend/` にあり、`http://localhost:8080` で待ち受ける。DB は `backend/fridgestock.db`。

## 1. 動いているか確かめる

```bash
curl -s http://localhost:8080/health          # {"status":"ok"} なら動いている
lsof -iTCP:8080 -sTCP:LISTEN                  # 誰が 8080 を使っているか
```

**Claude アプリを終了すると、ターミナルタブで動かしていた backend も止まる。** 作業を再開したら最初にここを確かめる。

## 2. 起動する

**プレビュー（`preview_start`）経由では起動しない。** 「starting」のまま止まることがある。ターミナルタブで直接動かす:

- `mcp__terminal__run_in_terminal` で `cwd` = `<リポジトリ>/backend`、`title` = `backend`（名前を付けないと後でタブを使い回せない）、コマンド `./target/debug/fridgestock-backend`
- ターミナルタブが使えない（無人の回など）ときは、Bash の `run_in_background` で `DATABASE_URL=sqlite://$PWD/fridgestock.db ./target/debug/fridgestock-backend > <スクラッチパッド>/backend.log 2>&1`。終わったら自分で起動したこの backend だけ止める（`lsof -tiTCP:8080 -sTCP:LISTEN` で確かめてから）
- 起動ログに次の 3 行が出れば OK（`read_terminal` で確認）
  - `WARN ... CORS: 全オリジンを許可しています（開発用）` … 開発では正常
  - `INFO ... 招待コード 49BA-1588 で参加できます` … 既存の在庫の家族
  - `INFO ... listening on http://0.0.0.0:8080`

バイナリがない・古いときは先にビルドする（Rust は PATH が必要。`~/.zshrc` には入っていない）:

```bash
cd backend && PATH=/opt/homebrew/opt/rustup/bin:$PATH cargo build
```

## 3. コードを変えたあと再起動する

1. ユーザーが動かしている backend を止める前に、止める理由を一言伝える（他のセッションが同じ backend で確認中のことがある）
2. `PATH=/opt/homebrew/opt/rustup/bin:$PATH cargo build`
3. 動かしているタブを `stop_terminal_tab` で止め、同じタブ（名前付きなら）か新しいタブで起動し直す
4. `/health` を確かめる

## 4. API を手で叩いて確かめる

テスト用の家族を作り、終わったら消す（`既存の在庫` は使い回さない・消さない）:

```bash
B=http://localhost:8080
T=$(curl -s -X POST $B/api/households -H 'content-type: application/json' \
      -d '{"name":"API確認"}' | python3 -c 'import sys,json;print(json.load(sys.stdin)["token"])')
curl -s $B/api/items -H "authorization: Bearer $T"
curl -s -X DELETE $B/api/household -H "authorization: Bearer $T" -w '%{http_code}\n'   # 204 で家族ごと削除
```

- 招待コードの参加（`/api/households/join`）は、同じ IP から 15 分に 5 回間違えると 429。わざと間違えるのは 1 回まで
- API の一覧は `backend/README.md`

## テスト

```bash
cd backend && PATH=/opt/homebrew/opt/rustup/bin:$PATH cargo test && PATH=/opt/homebrew/opt/rustup/bin:$PATH cargo clippy --all-targets
```
