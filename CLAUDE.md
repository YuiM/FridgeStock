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
- 変更はブランチを切って PR で main に入れる（main に直接コミットしない）
- このフォルダは複数の Claude セッションが同時に使うことがある。そのため
  - ブランチを切り替えるのは `git status --porcelain` が空のときだけ。`git stash` / `git reset` / `git checkout -- .` など他人の変更を消す操作をしない
  - `git add -A` を使わず、自分が変えたファイルだけを指定してコミットする（新規は `git add <パス>`、`git commit -- <パス...>`）
- 毎日の改善（下の「毎日の改善」）では、ブランチ作成・push・PR 作成は確認なしで行い、`daily/` と土曜の振り返りの `weekly/` の PR は CI がすべて合格したらマージしてよい（マージコミット・`--delete-branch`・最新コミットの SHA を確かめてから）。それ以外の push・マージはユーザーに頼まれたときだけ
- `pubspec.yaml`・`Cargo.toml`・`package.json` を変えるときは、同時に動いているセッションのビルドと衝突し得るので先に知らせる

### テスト（変えた部分に応じて通す）
- backend: `cargo test` と `cargo clippy --all-targets`（Rust は `PATH=/opt/homebrew/opt/rustup/bin:$PATH` が必要）
- mobile: `flutter analyze` と `flutter test`（画面の通し確認は `integration_test/`、スキル参照）
- web: `npm run lint` と `npm test`
- 在庫を変える操作（使った・捨てた・開けた など）を作った・直したときは、push の前に `fridgestock-app-verify` の「在庫を変える操作を作った・直したとき」の6つを確かめる

### Flutter
- Flutter 3.50。Material は `package:material_ui/material_ui.dart` を使う
- `Documents` は iCloud 同期下で、ビルド成果物に拡張属性が付いて codesign が失敗する。`mobile/build` は `~/Library/Caches/FridgeStock/mobile-build` へのシンボリックリンク。消したり付け替えたりしない

### 家族用サーバー（実際に家族が使っている）
- `deploy/home-mac/`（手順は同フォルダの README）。launchd で常駐、`127.0.0.1:8090`、DB は `~/Library/Application Support/FridgeStock/fridgestock.db`、Tailscale 経由で家族の端末から使う
- 開発・テストでは使わない（開発は 8080 の開発用 backend）。家族用の DB を直接いじったり、勝手に止めたり入れ替えたりしない。更新は、毎日の改善でマージしたあとに `deploy/home-mac/auto-update.sh` で自動で行う（2026-12-26 ユーザー決定。控え・確認・失敗したら前の版に戻す、まで行う。DB の形を変える変更は反映せずに止まり、ユーザーが決める）。無人の回で `install.sh` を直接使わない

### 開発 DB・backend
- backend はターミナルタブで動いていることが多い。ユーザーが動かしているものを勝手に止めない（止める・再起動するなら理由を言う）
- 開発 DB の家族「既存の在庫」（招待コード `49BA-1588`）の招待コードは作り直さない・削除しない。テストには自分で新しい家族を作り、最後に消す
- 招待コードの参加には回数制限がある（同じ IP から 15 分に 5 回間違えると 429）。わざと間違ったコードを何度も送らない

## 毎日の改善

- 4アプリ共通のやり方で回す：`/Users/yuichiromori/GitApp/CLAUDE.md` と共通スキル `daily-improve`（`/Users/yuichiromori/GitApp/.claude/skills/daily-improve/`）。定期実行 `gitapp-daily-improve` が毎日まわす（土曜は週の振り返りとスキルの改善。日程は共通 CLAUDE.md）
- 次にやることは `docs/backlog.md`、ペルソナ（家族）は `docs/personas.md`
- テストは、開発 backend（8080）と Web 版（`flutter build web` → 5180）を iPhone シミュレーターの Safari で開いて行う（家族は iPhone のブラウザ版を使っているため、ここがいちばん大事）。Flutter アプリは `fridgestock-app-verify`
- iPhone のシミュレーターでの確認は、人がいる回だけで行う（2026-12-27 ユーザー決定。共通スキルの「3a」）。無人の回は内蔵ブラウザ（375px）で確かめ、iPhone で見ることをレポートの「シミュレーターで確認すること」に書く。サーバーの起動（`preview_start` が断られたとき）・2台目の端末・日本語の文字切れの確かめ方は `fridgestock-app-verify` の「Web」
- **家族用サーバー（8090）には、テストで書き込まない・止めない**。反映は `daily/`・`weekly/` の PR をマージし、main の CI が合格したあとに `deploy/home-mac/auto-update.sh` を1回だけ、バックグラウンドで流す（共通スキルの「4b」）
- 家族に入っている版は `~/Library/Application Support/FridgeStock/deployed-sha`（コミットの SHA）。自動で反映できなかったものだけを、`docs/backlog.md` の「家族に未反映」に理由と一緒に書く
- ユーザーが「Go」と言ったら、`daily-improve` を FridgeStock で1周回す
