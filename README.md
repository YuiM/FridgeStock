# FridgeStock

冷蔵庫の在庫を家族で共有して管理するアプリです。目指すのは、家族みんなの「家にある食材の記憶」。冷蔵庫を開けるより速く「家にある？」が分かり、重複購入と食品ロスを減らします。家族が実際に毎日使っています。

- **backend** … Rust + axum + SQLite の API サーバー
- **mobile** … Flutter アプリ（iOS・Android・macOS、**ブラウザ版**も同じコード）。家族の iPhone はブラウザ版を Safari の「ホーム画面に追加」で使っています
- **web** … React + TypeScript の PC 向け管理画面

```mermaid
flowchart LR
  subgraph clients[クライアント]
    ios[iPhone<br/>Flutter]
    android[Android<br/>Flutter]
    mac[Mac<br/>Flutter]
    fweb[iPhone の Safari<br/>Flutter のブラウザ版]
    web[PC のブラウザ<br/>React]
  end
  api[backend<br/>Rust / axum]
  db[(SQLite)]
  ios & android & mac & fweb & web -- "HTTP + Bearer トークン" --> api
  api --> db
```

## できること

### 在庫の管理
- 食材の追加・編集・削除（名前、カテゴリ、数量と単位、保管場所、期限、メモ）
- 保管場所は 冷蔵 / 冷凍 / 野菜室 / 常温 の 4 つ
- 期限が近い順に並べる。アプリとブラウザ版は「期限切れ・今日まで・3日以内・まだ大丈夫・期限なし」の棚に分けて札を付ける（見た目の決まりは [docs/design.md](docs/design.md)）。期限は「3日後」「1週間後」などワンタップでも入れられる
- **早めに使う・献立のヒント**：家にある材料で作れる献立を、期限が近い棚の下に出す（アプリとブラウザ版）
- **名前から目安を入れる**：名前を打つと、カテゴリ・単位・保管場所・期限の目安が入る。打ち始めると名前の候補も出る
- **家にあります**：追加するときに、家に同じ物があれば知らせる（重複と置き忘れを防ぐ）。同じ名前・単位・場所・期限の物は、行を増やさず数量を足す
- 「使った」ボタンで数量を 1 減らし、0 になったら自動で一覧から消える。押し間違えは「取り消す」で戻せる
- 在庫数・3 日以内・期限切れ・場所ごとの件数のサマリー
- 名前検索（ひらがな・カタカナ・全角英数字の違いを気にせず、読みでも探せる）、保管場所での絞り込み（Web は列の並べ替えと「期限が近いものだけ」も）

### 店で「家にある？」
- ホームの上にいつもある検索欄に打つと、大きな字で答えが出る：「家にあります」（卵 2件・計 10個、いちばん近い期限はあと2日）／「家にありません」
- 場所で絞り込んでいても、家族の在庫すべてから探す（見えていない件数と「すべての場所で見る」を出す）
- 家にない物は、前回の内容のまま「買った」でそのまま在庫に入れられる

### よく買う物と買い物リスト
- **よく買う物**をホームから1タップで追加。家族で共有し、よく使う順に並ぶ
- 1タップ・買い物リストの「買った」で、期限の違う前の分が家にあれば「家に前の分 1本（2日超過）もあります」と知らせる
- **買い物リスト**（ホーム右上のカート）：よく買う物のうち、家で切らしている物・残りわずか（前回買った量の半分より少ない）な物を出す。前回買ったあとに捨てた物は、少なめの量を出す。LINE などに貼る文面もコピーできる

### 食品ロスを数える
- 編集画面の「捨てた」で、「使い切った」と分けて記録する（数量が2以上なら一部だけ捨てられる）
- 捨てた量を家族ごとに集計する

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
| ブラウザ版（iPhone の Safari、Flutter Web） | ✅ 家族が毎日使用中 | 開発用 backend と Web 版で確認 |
| 自動テスト | ✅ CI で毎回すべて成功 | backend（`cargo test` 30 件・clippy）/ mobile（`flutter analyze`・`flutter test` 115 件）/ web（lint・テスト 15 件）。2026-12-19 時点 |

## 構成

```
FridgeStock/
├── backend/   Rust + axum + SQLite      … API・家族・よく買う物・捨てた記録・回数制限・CORS（README あり）
├── mobile/    Flutter（Dart）            … iOS / Android / macOS アプリとブラウザ版（README あり）
├── web/       React + TypeScript + Vite … PC 向け管理画面（README あり）
├── deploy/home-mac/                     … 家族用サーバー（Mac ＋ Tailscale）の常駐・バックアップ（README あり）
└── docs/      ペルソナ・バックログ
```

| | 言語 / フレームワーク | 主なライブラリ |
|---|---|---|
| backend | Rust / axum 0.8 | sqlx（SQLite）、tower-http、sha2、rand |
| mobile | Dart / Flutter 3.50 | http、shared_preferences、material_ui |
| web | TypeScript / React 19 | Vite、Vitest、Testing Library |

詳しい使い方・API 一覧は各フォルダの README を見てください。

- [backend/README.md](backend/README.md) … 起動、環境変数、API 一覧、家族の仕組み、本番設定
- [mobile/README.md](mobile/README.md) … 画面、各 OS での起動、Android / macOS の準備
- [web/README.md](web/README.md) … 画面、起動、テスト
- [deploy/home-mac/README.md](deploy/home-mac/README.md) … 家族用サーバーの常駐・更新・バックアップ

## 家族用サーバー

家族のスマホからは、家の Mac で常駐させた backend（`127.0.0.1` だけで待ち受け）に、Tailscale の専用ネットワーク経由（https）でつなぎます。一般公開はしていません。DB は毎日バックアップします。手順は [deploy/home-mac/README.md](deploy/home-mac/README.md) を見てください。

- 開発用の backend（8080、`backend/fridgestock.db`）とは別のサーバー・別の DB です
- 家族用サーバーへの反映は `deploy/home-mac/auto-update.sh`（控えを取り、入れ替えて確かめ、だめなら前の版に戻す）で、毎日の改善のマージのあとに行います。DB の形を変える変更は自動では反映しません

## 動かし方（開発）

```bash
# 1. backend（http://localhost:8080）
cd backend && cargo run

# 2-a. モバイル（iOS シミュレーター / Android エミュレーター / Mac）
cd mobile && flutter run            # -d macos で Mac 版

# 2-b. ブラウザ版（家族の iPhone と同じもの）
cd mobile && flutter build web       # build/web を http://localhost:5180 などで配信して Safari で開く

# 2-c. Web 管理画面（http://localhost:5173）
cd web && npm install && npm run dev
```

テスト：backend `cargo test` と `cargo clippy --all-targets -- -D warnings`、mobile `flutter analyze && flutter test`、web `npm run lint && npm test`。毎日、ペルソナ（[docs/personas.md](docs/personas.md)）のシナリオでテストして、バックログ（[docs/backlog.md](docs/backlog.md)）→ 改善 → PR → CI 合格 → マージをまわしています。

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
| 12/05 | 家族用サーバー（家の Mac ＋ Tailscale）と iPhone 向けのブラウザ版 |
| 12/08〜 | 毎日の改善：よく買う物（1タップ・家族で共有）、「使った」の取り消し、買い物リスト、名前から目安・候補・読みで検索、「捨てた」の記録と集計、「家にあります」、店で「家にある？」 |

途中で見つけて直した主な問題:
- iOS / macOS のビルドが失敗する … `Documents` が iCloud 同期下にあり、ビルド成果物に拡張属性が付いて署名できなかった。`mobile/build` を同期外（`~/Library/Caches`）へのシンボリックリンクにして回避
- 招待コード欄で日本語キーボードが開き、余計な文字が入る … 英数キーボード＋自動で大文字に
- Web をスマホ幅で開くとページ全体が横にずれる … 読み上げ用の非表示テキストが表の外にはみ出していた

## 残っている課題

- **家族の削除が画面からできない** … API（`DELETE /api/household`）はあるが、アプリと Web にボタンがない
- **回数制限の記録がメモリ上だけ** … サーバーを再起動すると消える。複数台で動かすなら Redis などで共有が必要
- **ブラウザ版の読み込み直後の豆腐** … ブラウザ版（Flutter Web）は日本語のフォントをあとから読むため、開いて約2秒は日本語が □ になる（バックログ F-008・F-017。日本語フォントの同梱で直す予定）。チップの文字が切れたままになる問題は 2026-12-19 に直した
- **誰が操作したかの記録はない** … 招待コード方式のため個人を区別しない
