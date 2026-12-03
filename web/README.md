# FridgeStock web (React + TypeScript)

冷蔵庫在庫アプリの PC 向け管理画面。モバイルアプリ（`../mobile`）と同じ backend（`../backend`）を使います。

## できること

- 最初に「家族を作る」か「招待コードで参加」。トークンはこのブラウザの localStorage に保存（参加が取り消されていたら最初の画面に戻る）
- 「家族・招待コード」から招待コードの確認・コピー・作り直し、このブラウザで抜ける
- サマリー（在庫数・3日以内・期限切れ・保管場所ごとの件数）。「3日以内」「期限切れ」をクリックすると期限が近いものだけ表示
- 名前検索、保管場所での絞り込み、「期限が近いものだけ」の切り替え
- 表の見出しクリックで並べ替え（名前・場所・数量・期限。期限なしは常に最後）
- 数量の − / ＋（−は「使った」。0 になったら自動で削除）
- 追加・編集ダイアログ（期限は「3日後」などのワンタップ入力あり）、確認付きの削除
- ダークモード、スマホ幅（320px〜）対応

## 起動

先に backend を起動しておきます（`cd ../backend && cargo run`）。

```bash
npm install
npm run dev        # http://localhost:5173
```

接続先を変える場合は `VITE_API_BASE_URL` を指定します（既定: `http://localhost:8080`）。

```bash
VITE_API_BASE_URL=http://192.168.1.10:8080 npm run dev
```

本番ビルドでは https の接続先を指定し、backend 側の `CORS_ALLOWED_ORIGINS` にこの画面のオリジンを入れてください（`../backend/README.md` の「本番で動かすとき」）。

```bash
VITE_API_BASE_URL=https://api.example.com npm run build
```

## チェック

```bash
npm run lint       # oxlint
npm test           # vitest（fetch をメモリ上の簡易 backend に差し替えて画面を操作）
npm run build      # 型チェック + 本番ビルド
```

## 構成

```
src/
├── App.tsx                    # 画面全体・データ取得・操作
├── api.ts                     # backend との通信
├── types.ts                   # Item / 保管場所 / カテゴリ
├── utils.ts                   # 期限計算・表示・並べ替え
└── components/
    ├── SummaryCards.tsx
    ├── ItemTable.tsx
    └── ItemDialog.tsx
```
