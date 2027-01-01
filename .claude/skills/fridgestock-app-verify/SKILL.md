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
- `flutter build web` → プレビュー設定 `fridgestock-mobile-web`（`GitApp/.claude/launch.json`、`build/web` を 5180 番で配信）
- **無人の回で `preview_start` が断られたら**、Bash の `run_in_background` で起動し、終わったら自分で起動したものだけ止める（`lsof -tiTCP:<ポート> -sTCP:LISTEN` で PID を確かめてから kill。8090 は家族用なので触らない）:
  - backend: `cd backend && DATABASE_URL=sqlite://$PWD/fridgestock.db ./target/debug/fridgestock-backend`
  - Web 版: `python3 -m http.server 5180 --bind 127.0.0.1 -d mobile/build/web`
  - PC 管理画面（F5）: `cd web && npx vite --port 5173 --strictPort --host 127.0.0.1`（DietApp と同時に使わない）
- 内蔵ブラウザで確かめるときは `resize_window` の mobile（375px）。**古い `main.dart.js` を避けるため URL に毎回ちがうクエリ**（`?v=日付`）を付ける（F-015）
- **2台目の端末（家族の別の人）**は、別オリジン `http://localhost:5180` を新しいタブで開く（`127.0.0.1:5180` とは保存場所が別なので、別の端末として参加できる）
- 画面が切り替わった直後のタップは当たらないことがある。画面遷移のあとは 1〜2 秒待ってからスクリーンショットで位置を確かめて押す
- **日本語が豆腐（□）で出る（F-017）のは、はじめに画面から入ると見えにくい**（フォントが先に届くため）。確かめるときは、家族に参加したあと**再読み込みしてホームを直接開く**。内蔵ブラウザの画面が表示されていないとき（`tabs_context` に hidden と出る）は描き直しが遅れるので、豆腐の秒数は測らない
- **文字を大きくしたとき（F4）**は、内蔵ブラウザの JavaScript で `document.documentElement.style.fontSize='32px'` にすると、Flutter の文字が2倍になる（16px が標準。終わったら `''` に戻す）。iPhone の設定は `mobile/web/index.html` の `text-size` が倍率（1〜2倍）にして渡す。iPhone の設定が実際に届くかは、シミュレーターで「文字サイズ」を変えて確かめる（F-042）
- **内蔵ブラウザの大きさは、ページを開いたあとに `resize_window` で決める**（空のタブには効かない・開く前に決めると途中で変わることがある）。タップの位置は、直前のスクリーンショットに書かれた `coordinate frame` で数える（375 ではなく 692 など）。入力の前に1枚撮って位置を確かめる
- **家族の変更が届くまでの時間（F-033）**は、画面を撮り続けずに数字で測る：一時 DB の `items.created_at` と、もう1台のタブの `performance.getEntriesByType('resource')` の `/api/items` の時刻（`performance.timeOrigin + startTime`）の差
- **辞書（`food_guide.dart`）を足したら**、まとめて追加の画面に並べて「目安」と「家に前の分もあります」を見る。1行に並べた名前は同じ物になるので、似ていても別の物（ポカリとアクエリアス）は行を分ける。「冷凍〜」「〜缶」「〜ジャム」のような複合語も試す。**引き方（`lookup`・`estimate`）を変えたら、main の辞書を一時的にテスト側へ写し、語の総当たりの組み合わせで前後の日数を比べる**（2026-12-26：代表の名前だけで確かめて、「ぶり大根」「えびマヨ」の期限が延びたのを確認役に見つけられた）。期限は、迷ったら短いほうにする
- テスト用の家族は最後に消す（画面に「家族を消す」はない＝F-007）。内蔵ブラウザの JavaScript で、家族名が自分の作ったものか確かめてから `DELETE /api/household`（トークンは表示しない）。トークンは `localStorage` にある（Web 版は `flutter.household_token`＝JSON の文字列、PC 管理画面 5173 は `fridgestock.household_token`）。`GET /api/household` の `name` が自分の家族名と一致したときだけ消す
- **作業ツリー（`git worktree`。週の振り返りなど、手元のチェックアウトを切り替えられないとき）で確かめる**（2026-12-19）：作業ツリーを iCloud の外（スクラッチパッド）に置けば `mobile/build` のシンボリックリンクは要らない。`cd backend && cargo build`、`cd mobile && flutter pub get && flutter build web`（約1分）、PC 管理画面は `cd web && npm ci`。backend は開発 DB を使わず空の DB で起動すると、「既存の在庫」の家族に触れず、後片付けも DB ファイルを消すだけで済む：`DATABASE_URL='sqlite://<スクラッチパッド>/fs.db?mode=rwc' ./target/debug/fridgestock-backend`
- **引っぱって更新は内蔵ブラウザでは試せない**（マウスのドラッグでは Flutter Web が引っぱりにならない）。ほかの端末の変更が届いたかは、URL のクエリを変えて開き直して確かめ、「引っぱって更新」自体は未検証として土曜のリストに回す
- **2台で確かめるとき**は、片方で変えたあと、もう片方を**開き直さずに**見る（家族の記録がすぐ届くか＝F-033。開き直すと分からない）

- **通しの在庫を API で入れるとき**は、場所は `fridge`・`freezer`・`vegetable`・`pantry`、カテゴリも英語（`meat`・`dairy` など。日本語でも 201 で入ってしまうので間違いに気づきにくい）。API で入れた物は「よく買う物」に残らないので、「この7日の記録」の数は画面から足した物で確かめる
- 内蔵ブラウザはコピー（クリップボード）を許可しない。「コピーしました」が出ないのはそのため（出ないままになるのは F-059）

## 在庫を変える操作を作った・直したとき（push の前に見る）

2026-12-26〜31 の確認役の指摘は、二度押し・取り消しの途中の失敗、表示と集計のずれ、テスト不足に集まっていた。「使った・捨てた・開けた・作った・まとめて追加」のような、在庫を変える操作では、次を自分で確かめてから push する。当てはまらないものは、PR の本文に理由を1行書く。

1. **二度押し**：同じボタンを続けて2回押す。2回目が、閉じたあとの画面や、ずれてきた下の行の「使った」に当たらないか
2. **続けて別の操作**：お知らせが消える前に別の物を操作する。お知らせと「取り消す」が最後の操作のものか（F-058）
3. **途中の失敗**：何件か送る操作は、1件目・途中・最後で失敗する場合を自動テストにする。**取り消しの側も同じ**。済んだ物・まだの物・分からない物を分けて知らせるか
4. **返事だけ切れる**：届いたのに返事がない場合、もう一度押して二重に減らないか（F-050）
5. **数が合うか**：操作と取り消しのあとで、お知らせの文の数・一覧・検索の「家にあります」・買い物リスト・「この7日の記録」が同じ数を言うか。画面で足した初めの値（数量・単位）と、手で直した値の両方で見る
6. **テストが本当に見ているか**：足したテストごとに、直した所をわざと戻して落ちることを確かめる（戻した変更は必ず元に戻し、`git diff` で見る）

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
