# FridgeStock

冷蔵庫の在庫を家族で共有して管理するアプリです。食材の数量と賞味・消費期限を記録し、期限が近いもの・切れたものをひと目で分かるようにします。

- **backend** … Rust + axum + SQLite の API サーバー
- **mobile** … Flutter アプリ（iOS・Android・macOS）
- **web** … React + TypeScript の PC 向け管理画面

```mermaid
flowchart LR
  subgraph clients[クライアント]
    ios[iPhone<br/>Flutter]
    android[Android<br/>Flutter]
    mac[Mac<br/>Flutter]
    web[ブラウザ<br/>React]
  end
  api[backend<br/>Rust / axum]
  db[(SQLite)]
  ios & android & mac & web -- "HTTP + Bearer トークン" --> api
  api --> db
```

## できること

### 在庫の管理
- 食材の追加・編集・削除（名前、カテゴリ、数量と単位、保管場所、期限、メモ）
- 保管場所は 冷蔵 / 冷凍 / 野菜室 / 常温 の 4 つ
- 期限が近い順に並べ、期限切れは赤、3 日以内はオレンジで表示。期限は「3日後」「1週間後」などワンタップでも入れられる
- 「使った」ボタンで数量を 1 減らし、0 になったら自動で一覧から消える
- 在庫数・3 日以内・期限切れ・場所ごとの件数のサマリー
- 名前検索、保管場所での絞り込み（Web は列の並べ替えと「期限が近いものだけ」も）

### 家族で共有（招待コード方式）
- 最初に「家族を作る」と 8 文字の招待コード（例 `6ZSE-PK7Q`）が発行される
- 家族は「招待コードで参加」にコードを入れるだけ。個人アカウントやパスワードはない
- 同じ家族の在庫だけが見える。他の家族の在庫は見えない・触れない
- 家族画面で招待コードの確認・コピー・作り直し、その端末だけ抜ける

## 対応状況

| 環境 | 状態 | 確認方法 |
|---|---|---|
| iOS（iPhone 17 Pro シミュレーター） | ✅ 在庫・家族機能とも | 実機相当の画面で操作 |
| Android（Pixel 8 / Android 16 エミュレーター） | ✅ 在庫・家族機能とも | 実機相当の画面で操作 |
| macOS デスクトップ | ✅ 在庫・家族機能とも | アプリを起動して操作 |
| Web 管理画面（PC・スマホ幅 320px〜） | ✅ 在庫・家族機能とも | ブラウザで操作 |
| 自動テスト | ✅ 53 件すべて成功 | backend 22 / mobile 16 / web 15 |

## 構成

```
FridgeStock/
├── backend/   Rust + axum + SQLite      … API・家族・回数制限・CORS（README あり）
├── mobile/    Flutter（Dart）            … iOS / Android / macOS アプリ（README あり）
└── web/       React + TypeScript + Vite … PC 向け管理画面（README あり）
```

| | 言語 / フレームワーク | 主なライブラリ | コード量（概算） |
|---|---|---|---|
| backend | Rust / axum 0.8 | sqlx（SQLite）、tower-http、sha2、rand | 本体 約 1,200 行・テスト 約 480 行 |
| mobile | Dart / Flutter 3.50 | http、shared_preferences、material_ui | 本体 約 1,650 行・テスト 約 430 行 |
| web | TypeScript / React 19 | Vite、Vitest、Testing Library | 約 2,300 行（テスト・CSS 含む） |

詳しい使い方・API 一覧は各フォルダの README を見てください。

- [backend/README.md](backend/README.md) … 起動、環境変数、API 一覧、家族の仕組み、本番設定
- [mobile/README.md](mobile/README.md) … 画面、各 OS での起動、Android / macOS の準備
- [web/README.md](web/README.md) … 画面、起動、テスト

## 動かし方（開発）

```bash
# 1. backend（http://localhost:8080）
cd backend && cargo run

# 2-a. モバイル（iOS シミュレーター / Android エミュレーター / Mac）
cd mobile && flutter run            # -d macos で Mac 版

# 2-b. Web 管理画面（http://localhost:5173）
cd web && npm install && npm run dev
```

初めて開くと「家族を作る / 招待コードで参加」の画面になります。

## セキュリティの考え方

- **端末ごとのトークン**: 家族の作成・参加のたびに端末用のランダムなトークン（256 bit）を発行。DB には SHA-256 のハッシュだけ保存し、平文は持たない
- **家族ごとの分離**: すべての在庫 API が呼び出し元の家族で絞り込む。他の家族のアイテム ID を指定しても「見つからない」（404）を返し、存在を明かさない
- **招待コードの総当たり対策**: 参加の失敗を同じ IP で 15 分 5 回、全体で 15 分 200 回までに制限し、超えたら `429`（`Retry-After` 付き）
- **通信**: 本番は https 前提（`APP_ENV=production` では https のオリジン指定がないと起動しない）。CORS は本番で許可オリジンだけに絞る。Android の release ビルドは平文 http を禁止

## 開発の経緯

| 日付 | 内容 |
|---|---|
| 12/01 | backend（在庫 API・SQLite）、Flutter アプリ（一覧・追加・編集・「使った」）、React 管理画面を作成。iOS シミュレーターで確認 |
| 12/02 | Android 対応（Android Studio なしで SDK とエミュレーターを用意）。GitHub に公開（作成者名は GitHub の非公開メールに変更）。家族ごとの在庫分け（招待コード方式）を backend・アプリ・Web に実装し、既存データは家族「既存の在庫」に移行 |
| 12/03 | 招待コードの回数制限。Android で家族機能を確認。macOS デスクトップ版を追加。家族削除 API と本番向けの CORS / https 設定 |

途中で見つけて直した主な問題:
- iOS / macOS のビルドが失敗する … `Documents` が iCloud 同期下にあり、ビルド成果物に拡張属性が付いて署名できなかった。`mobile/build` を同期外（`~/Library/Caches`）へのシンボリックリンクにして回避
- 招待コード欄で日本語キーボードが開き、余計な文字が入る … 英数キーボード＋自動で大文字に
- Web をスマホ幅で開くとページ全体が横にずれる … 読み上げ用の非表示テキストが表の外にはみ出していた
- Flutter Web だけ、場所フィルタのボタンの日本語が途中で切れる（iOS / Android / macOS では正常。未解決）

## 残っている課題

- **家族の削除が画面からできない** … API（`DELETE /api/household`）はあるが、アプリと Web にボタンがない
- **回数制限の記録がメモリ上だけ** … サーバーを再起動すると消える。複数台で動かすなら Redis などで共有が必要
- **リバースプロキシの後ろでの実 IP** … プロキシの後ろに置くと全員が同じ IP 扱いになり、回数制限が全員まとめてかかる
- **Flutter Web の日本語ボタン切れ** … 上記のとおり Web 版 Flutter だけの表示崩れ
- **誰が操作したかの記録はない** … 招待コード方式のため個人を区別しない
