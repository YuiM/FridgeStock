# FridgeStock

冷蔵庫の在庫を家族で共有するアプリ。ユーザーとは日本語で話す。

- `backend/` … Rust + axum + SQLite の API（`backend/README.md`）
- `mobile/` … Flutter アプリ（iOS・Android・macOS・Web）（`mobile/README.md`）
- `web/` … Vite + React + TypeScript の PC 向け管理画面（`web/README.md`）

家族は招待コード方式（個人アカウント・パスワードなし、端末ごとの Bearer トークン）。

## 作業手順はスキルにある

| やること | スキル |
|---|---|
| backend の起動・再起動・動作確認 | `fridgestock-backend` |
| アプリのビルドと画面確認（iOS / Android / macOS / Web） | `fridgestock-app-verify` |
| 開発 DB の確認用データの片付け | `fridgestock-dev-db-cleanup` |
| 本番向けビルド・本番設定での起動 | `fridgestock-release` |

## 守ること

### git
- コミット作成者はリポジトリ設定の `YuiM <25558306+YuiM@users.noreply.github.com>` のまま（本名を出さない）
- このフォルダは複数の Claude セッションが同時に使うことがある。そのため
  - ブランチを切り替えない・作らない。`git stash` / `git reset` / `git checkout -- .` など他人の変更を消す操作をしない
  - `git add -A` を使わず、自分が変えたファイルだけを指定してコミットする（新規は `git add <パス>`、`git commit -- <パス...>`）
  - push はユーザーに頼まれたときだけ
- `pubspec.yaml`・`Cargo.toml`・`package.json` を変えるときは、同時に動いているセッションのビルドと衝突し得るので先に知らせる

### テスト（変えた部分に応じて通す）
- backend: `cargo test` と `cargo clippy --all-targets`（Rust は `PATH=/opt/homebrew/opt/rustup/bin:$PATH` が必要）
- mobile: `flutter analyze` と `flutter test`（画面の通し確認は `integration_test/`、スキル参照）
- web: `npm run lint` と `npm test`

### Flutter
- Flutter 3.50。Material は `package:material_ui/material_ui.dart` を使う
- `Documents` は iCloud 同期下で、ビルド成果物に拡張属性が付いて codesign が失敗する。`mobile/build` は `~/Library/Caches/FridgeStock/mobile-build` へのシンボリックリンク。消したり付け替えたりしない

### 家族用サーバー（実際に家族が使っている）
- `deploy/home-mac/`（手順は同フォルダの README）。launchd で常駐、`127.0.0.1:8090`、DB は `~/Library/Application Support/FridgeStock/fridgestock.db`、Tailscale 経由で家族の端末から使う
- 開発・テストでは使わない（開発は 8080 の開発用 backend）。家族用の DB を直接いじったり、勝手に止めたり入れ替えたりしない。更新はユーザーに頼まれたときに `install.sh` で

### 開発 DB・backend
- backend はターミナルタブで動いていることが多い。ユーザーが動かしているものを勝手に止めない（止める・再起動するなら理由を言う）
- 開発 DB の家族「既存の在庫」（招待コード `49BA-1588`）の招待コードは作り直さない・削除しない。テストには自分で新しい家族を作り、最後に消す
- 招待コードの参加には回数制限がある（同じ IP から 15 分に 5 回間違えると 429）。わざと間違ったコードを何度も送らない
