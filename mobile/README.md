# FridgeStock mobile (Flutter)

冷蔵庫の在庫を管理するモバイルアプリ。データは `../backend` の API に保存します。

## 画面

- **在庫一覧** … 在庫数・3日以内・期限切れのサマリー、保管場所（冷蔵/冷凍/野菜室/常温）での絞り込み、名前検索、引っ張って更新。期限が近い順に並び、期限切れは赤・3日以内はオレンジで表示。
- **「使った」ボタン（⊖）** … 数量を 1 減らす。0 になったら一覧から消える。
- **追加・編集** … 名前、カテゴリ、数量（±ボタン・単位候補つき）、保管場所、期限（カレンダー or 「3日後」などのワンタップ）、メモ。編集画面右上から削除。

## 起動

先に backend を起動しておきます（`cd ../backend && cargo run`）。

```bash
flutter run                 # 接続中のシミュレータ/実機
flutter run -d chrome       # ブラウザで確認
```

### API の接続先

| 実行環境 | 既定の接続先 |
|---|---|
| iOS シミュレータ / Web | `http://localhost:8080` |
| Android エミュレータ | `http://10.0.2.2:8080` |

実機では PC の LAN 上の IP を指定してください。

```bash
flutter run --dart-define=API_BASE_URL=http://192.168.1.10:8080
```

開発用に http 接続を許可しています（iOS: `NSAllowsLocalNetworking`、Android: `usesCleartextTraffic`）。本番では https にして外してください。

## テスト

```bash
flutter analyze
flutter test
```

## 構成

```
lib/
├── main.dart                    # テーマ・日本語ロケール
├── models/item.dart             # Item / 保管場所 / カテゴリ / 期限計算
├── api/api_client.dart          # backend との通信
├── state/inventory_store.dart   # 一覧の状態（ChangeNotifier）
├── screens/home_screen.dart     # 在庫一覧
├── screens/item_form_screen.dart# 追加・編集
└── widgets/item_tile.dart       # 一覧の1行
```

## 注意

- **iCloud 同期フォルダでの iOS ビルド**: `Documents` が iCloud 同期下にあると、ビルド成果物に拡張属性が付いて codesign が失敗する（"resource fork, Finder information, or similar detritus not allowed"）。そのため `build/` は `~/Library/Caches/FridgeStock/mobile-build` へのシンボリックリンクにしてある。
- Flutter Web 表示のときだけ、場所フィルタのチップの日本語ラベルが途中で切れる。iOS シミュレータでは正しく表示されることを確認済み。
