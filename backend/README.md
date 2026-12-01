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

## テスト

```bash
cargo test
```

## API

エラーは常に `{"error": "メッセージ"}` 形式で返ります。

| メソッド | パス | 説明 |
|---|---|---|
| GET | `/health` | 死活確認 |
| GET | `/api/items` | 一覧（期限が近い順、期限なしは最後） |
| POST | `/api/items` | 追加 → 201 |
| GET | `/api/items/{id}` | 1件取得 |
| PATCH | `/api/items/{id}` | 部分更新 |
| DELETE | `/api/items/{id}` | 削除 → 204 |
| POST | `/api/items/{id}/consume` | `{"amount": n}` だけ減らす。0 になったら削除して 204 |
| GET | `/api/summary?soon_days=3` | 総数・期限切れ数・期限間近数・場所別件数 |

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
