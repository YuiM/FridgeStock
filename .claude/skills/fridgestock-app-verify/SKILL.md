---
name: fridgestock-app-verify
description: FridgeStock の Flutter アプリ（mobile/）を iOS シミュレーター・Android エミュレーター・macOS・Web でビルドして起動し、画面で動作を確かめる。スクリーンショットが撮れない環境でも、integration_test でアプリ自身に画面を書き出させて通しで確認できる。アプリの変更を実機・デスクトップで確かめたいときに使う。
---

# FridgeStock アプリのビルドと画面確認

作業場所は `mobile/`。先に backend が動いていること（`fridgestock-backend` スキル）。

## 共通の注意

- **`mobile/build` は `~/Library/Caches/FridgeStock/mobile-build` へのシンボリックリンク。** `Documents` が iCloud 同期下のため、そのままだと成果物に拡張属性が付き codesign が失敗する（"resource fork, Finder information, or similar detritus not allowed"）。リンクを消したり付け替えたりしない。消えていたら作り直す:
  `mkdir -p ~/Library/Caches/FridgeStock/mobile-build && ln -s ~/Library/Caches/FridgeStock/mobile-build build`
- 変更後は `flutter analyze` と `flutter test` を通す
- 接続先の既定: iOS シミュレーター・macOS・Web は `http://localhost:8080`、Android エミュレーターは `http://10.0.2.2:8080`。変えるときは `--dart-define=API_BASE_URL=...`

## プラットフォームごとの起動

### iOS シミュレーター
- 見せるときは iOS Simulator ツールの `attach` を先に呼んで、それからビルドする
- `flutter build ios --simulator --debug` → `launch` で `build/ios/iphonesimulator/Runner.app`
- または `flutter run -d <シミュレーター名>`

### Android エミュレーター（Android Studio なし）
```bash
export JAVA_HOME=/opt/homebrew/opt/openjdk@21/libexec/openjdk.jdk/Contents/Home
~/Library/Android/sdk/emulator/emulator -avd FridgeStock_Pixel   # 長く動くので run_in_background
flutter run -d emulator-5554
```
- 初回セットアップは `mobile/README.md` の「Android の準備」

### macOS
```bash
flutter build macos --debug
open build/macos/Build/Products/Debug/FridgeStock.app
```
- App Sandbox が有効。通信には `macos/Runner/*.entitlements` の `com.apple.security.network.client` が必要
- 参加情報はサンドボックス内（`~/Library/Containers/com.fridgestock.fridgestock/`）に残る

### Web
- `flutter build web` → プレビュー設定 `fridgestock-mobile-web`（`Documents/Githu/.claude/launch.json`、`build/web` を 5180 番で配信）
- 以前あった「Web だけ場所フィルタの日本語ラベルが切れる」問題は Flutter 3.50 では再現しない（2026-12-05 確認）

## 画面の通し確認（integration_test）

computer-use や `screencapture` でスクリーンショットが撮れない（Claude アプリに画面収録の権限がない）ときも、これで確認できる。アプリ自身が画面を PNG で書き出す。

```bash
flutter test integration_test/screens_test.dart -d macos --dart-define=PHASE=1 2>&1 | grep -E "SHOT|CHECK|timeout|Expected|Actual|passed|failed"
flutter test integration_test/screens_test.dart -d macos --dart-define=PHASE=2 2>&1 | grep -E "SHOT|CHECK|timeout|Expected|Actual|passed|failed"
```

- **PHASE=1:** はじめに画面 → 家族を作る → 追加・編集・「使った」・絞り込み → 家族画面（招待コード表示・コピー・作り直し）
- **PHASE=2:** 別プロセスで起動し直して、参加したままか → 抜ける → 確認用の家族を `DELETE /api/household` で削除 → `49BA-1588` で参加して既存の在庫が見えるか → 抜ける
- PHASE=1 と 2 は続けて実行する（1 だけで止めると確認用の家族が DB に残る）
- 結果は `CHECK ...` の行。スクリーンショットのパスは `SHOT ...` の行（macOS では `~/Library/Containers/com.fridgestock.fridgestock/Data/tmp/fridgestock-shots/`）。`Read` で開いて目で確かめる
- ユーザーに見せる画像は、セッションから開ける場所（共有ノートのフォルダなど）にコピーしてからパスを伝える
- `-d macos` 以外（iOS シミュレーター・Android エミュレーター）でも動く。その場合 PNG は端末内の一時フォルダに出る
- 失敗したら `timeout waiting for ...` の Finder を見る。画面遷移の途中で押すと当たらない（`settle` を増やす）
- 招待コードを間違えて送る確認は入れない（回数制限があり、他のセッションも同じ backend を使う）
- 画面の文言やキー（`ValueKey('save-button')` など）を変えたら、このテストも合わせて直す
