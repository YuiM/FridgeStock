# FridgeStock backend (Rust + axum)

冷蔵庫在庫管理アプリの API サーバー。SQLite に保存します。

## 起動

```bash
cargo run
```

| 環境変数 | 既定値 | 説明 |
|---|---|---|
| `DATABASE_URL` | `sqlite://fridgestock.db` | SQLite ファイル（なければ作成） |
| `PORT` | `8080` | 待ち受けポート（`0.0.0.0` で待ち受け） |
| `RUST_LOG` | `fridgestock_backend=debug,tower_http=info` | ログレベル |
| `BIND_ADDR` | `0.0.0.0` | 待ち受けアドレス。リバースプロキシの後ろに置くなら `127.0.0.1` |
| `CORS_ALLOWED_ORIGINS` | なし（全オリジン許可） | ブラウザから呼べるオリジンをカンマ区切りで列挙（例: `https://app.example.com`） |
| `STATIC_DIR` | なし | 指定すると、API 以外のパスでそのフォルダ（Flutter Web のビルドなど）を配る。知らないパスは `index.html`、`Cache-Control: no-cache` |
| `APP_ENV` | なし | `production` にすると `CORS_ALLOWED_ORIGINS`（https のみ）の指定が必須になり、なければ起動しない |

## 本番で動かすとき（CORS / https）

backend 自体は http で待ち受けます。本番では https を終端するリバースプロキシ（Caddy・nginx・ロードバランサーなど）の後ろに置き、外からは https だけで受けてください。

```bash
APP_ENV=production \
CORS_ALLOWED_ORIGINS=https://admin.example.com \
BIND_ADDR=127.0.0.1 \
DATABASE_URL=sqlite:///var/lib/fridgestock/fridgestock.db \
./fridgestock-backend
```

- **CORS**: 開発では Vite（`:5173`）や Flutter Web のポートが変わっても動くよう全オリジン許可。本番では Web 管理画面（と Flutter Web を出すならそのオリジン）だけを `CORS_ALLOWED_ORIGINS` に列挙する。許可するのは `GET/POST/PATCH/DELETE` と `Authorization`・`Content-Type` ヘッダー、`Retry-After` を読めるようにする。認証は Cookie ではなく Bearer トークンなので credentials は許可しない
- **https**: トークンを平文で流さないため、本番の接続先は必ず https にする
  - Web: `VITE_API_BASE_URL=https://api.example.com npm run build`
  - アプリ: `flutter build ... --dart-define=API_BASE_URL=https://api.example.com`
  - Android の release ビルドは平文通信を禁止済み（debug/profile だけ許可）。iOS/macOS の `NSAllowsLocalNetworking` はローカルネットワーク（localhost・`.local`・IP 直指定）だけを許す設定で、インターネット上の http は元々通らない
- **回数制限の IP**: 招待コードの回数制限は接続元 IP で数える。同じ機械（127.0.0.1 / ::1）のリバースプロキシから来たときだけ、`X-Forwarded-For` の最後の値を使う。プロキシは、この値を自分で書く（または最後に足す）設定にする。別の機械のプロキシ越しは、全員まとめての扱いになる

## テスト

```bash
cargo test
```

## 家族（招待コード方式）

在庫は家族ごとに分かれています。個人アカウントやパスワードはありません。

1. 誰かが `POST /api/households` で家族を作る → 招待コード（`XXXX-XXXX`）と、その端末用のトークンが返る
2. 家族は `POST /api/households/join` に招待コードを送って参加 → その端末用のトークンが返る
3. 在庫 API は `Authorization: Bearer <token>` を付けて呼ぶ。トークンのない／無効なリクエストは 401

- トークンは端末ごとに別。DB には SHA-256 のハッシュだけ保存
- 招待コードは作り直せる（古いコードでは参加できなくなる。参加済みの端末はそのまま）
- 他の家族のアイテム ID を指定しても 404（存在を明かさない）
- 家族の削除（`DELETE /api/household`）は参加している端末なら誰でもできる。在庫・全端末のトークン・招待コードがまとめて消える。参加端末が 0 台の家族は、招待コードで参加してから削除する
- 招待コードの総当たり対策として、参加 API（`/api/households/join`）の失敗回数を制限
  - 同じ接続元 IP: 15 分で 5 回間違えると、その IP は最大 15 分 `429 Too Many Requests`（`Retry-After` ヘッダー付き。正しいコードでも拒否）
  - 全体: 15 分で合計 200 回の失敗があると、全員の参加を一時停止（IP を変えながらの攻撃対策）
  - 参加に成功すると、その IP の失敗回数はリセット
  - 記録はメモリ上だけ（再起動で消える）。複数台で動かすなら Redis などで共有が必要
  - IP は直接つながった相手のもの。リバースプロキシの後ろに置く場合は、プロキシが付ける実 IP を信頼する設定が必要（未対応）

### 既存データの移行

家族機能より前のデータは、起動時の移行で家族「既存の在庫」にまとめられます。その招待コードは起動ログに出ます。

```
INFO 既存の在庫は家族「既存の在庫」にまとめてあります。招待コード XXXX-XXXX で参加できます
```

## API

エラーは常に `{"error": "メッセージ"}` 形式で返ります。🔒 は `Authorization: Bearer <token>` が必要です。

| メソッド | パス | 説明 |
|---|---|---|
| GET | `/health` | 死活確認 |
| POST | `/api/households` | `{"name"}` で家族を作る → 201 `{household, token}` |
| POST | `/api/households/join` | `{"invite_code"}` で参加 → `{household, token}`。間違いが続くと 429 |
| GET 🔒 | `/api/household` | 自分の家族（名前・招待コード・参加端末数） |
| POST 🔒 | `/api/household/invite-code` | 招待コードを作り直す |
| DELETE 🔒 | `/api/session` | この端末だけ家族から抜ける → 204 |
| DELETE 🔒 | `/api/household` | 家族ごと削除 → 204。在庫と全端末の参加も消える（元に戻せない） |
| GET 🔒 | `/api/items` | 一覧（期限が近い順、期限なしは最後） |
| POST 🔒 | `/api/items` | 追加 → 201 |
| GET 🔒 | `/api/items/{id}` | 1件取得 |
| PATCH 🔒 | `/api/items/{id}` | 部分更新 |
| DELETE 🔒 | `/api/items/{id}` | 削除 → 204 |
| POST 🔒 | `/api/items/{id}/consume` | `{"amount": n}` だけ減らす。0 になったら削除して 204 |
| POST 🔒 | `/api/items/{id}/discard` | 捨てた（F-004）。`{"amount": n}`（省略で残り全部）だけ減らし、捨てた記録を残す → `{"item": 在庫 or null, "discard": 記録}` |
| DELETE 🔒 | `/api/discards/{id}` | 捨てた記録を消す（取り消し用。在庫の戻しはアプリ）→ 204 |
| GET 🔒 | `/api/discards/summary?days=30` | この N 日（1〜365、既定 30）で捨てた回数と、よく捨てる物（最大5件）→ `{"days","count","top":[{"name","times"}]}` |
| GET 🔒 | `/api/activity?days=7` | 今日を含むこの N 日（1〜31、既定 7）の記録（F-024）→ `{"days","today","active_days":[日付],"added","discarded","discarded_before"}`。日の境目はサーバーの時刻帯。使い切った物の日時は残らないので `active_days` は「少なくともこの日」 |
| GET 🔒 | `/api/summary?soon_days=3` | 総数・期限切れ数・期限間近数・場所別件数 |
| GET 🔒 | `/api/quick-adds` | よく買う物（家族で共有）。回数が多い順、家族ごとに最大100件 |
| POST 🔒 | `/api/quick-adds` | `{"name","category","quantity","unit","location","expiry_days"}` 追加したことを覚える（回数 +1、名前の大文字小文字・前後の空白は同じ物） |
| POST 🔒 | `/api/quick-adds/restore` | `count`・`last_used` も含めて内容をそのまま置く（取り消し用） |
| DELETE 🔒 | `/api/quick-adds?name=…` | 候補から外す → 204 |
| POST 🔒 | `/api/quick-adds/import` | `{"items":[…]}` 端末に残っていた履歴を合流（回数は足す、内容は最後に使ったほう）→ 合流後の一覧 |

### 一覧のクエリ

- `location` … `fridge`（冷蔵）/ `freezer`（冷凍）/ `vegetable`（野菜室）/ `pantry`（常温）
- `category` … カテゴリ完全一致
- `q` … 名前の部分一致
- `expiring_within_days` … 今日から N 日以内に期限が来るもの（期限切れを含む）

### アイテム

```json
{
  "id": "uuid",
  "name": "卵",
  "category": "egg",
  "quantity": 6.0,
  "unit": "個",
  "location": "fridge",
  "expiry_date": "2026-12-10",
  "note": null,
  "created_at": "2026-12-01T07:42:06Z",
  "updated_at": "2026-12-01T07:42:06Z"
}
```

追加時は `name` 以外省略可（`category`=`other`, `quantity`=1, `unit`=`個`, `location`=`fridge`）。
PATCH では `expiry_date` / `note` に `null` を送るとクリア、省略すると変更なしです。
