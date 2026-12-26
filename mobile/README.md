# FridgeStock mobile (Flutter)

冷蔵庫の在庫を管理するモバイルアプリ。データは `../backend` の API に保存します。

## 画面

- **はじめに** … 「家族を作る」か「招待コードで参加」。参加するとトークンを端末に保存（shared_preferences）し、次回から自動で在庫画面へ。参加が取り消されていたら（401）この画面に戻る
- **家族**（在庫画面右上の人アイコン）… 家族名、参加端末数、招待コード（コピー可）、招待コードの作り直し、この端末で抜ける
- **在庫一覧** … 期限ごとの棚（期限切れ・今日まで・3日以内・まだ大丈夫・期限なし）、保管場所（冷蔵/冷凍/野菜室/常温）での絞り込み、いつも上にある検索欄（「家にあります／ありません」を大きく答える）、引っ張って更新。「追加」と「よく買う物」は下の帯。期限が近い順に並ぶ。見た目の決まりは [docs/design.md](../docs/design.md)。
- **「使った」ボタン** … 数量を 1 減らす。0 になったら一覧から消える。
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
| iOS シミュレータ / Web / macOS | `http://localhost:8080` |
| Android エミュレータ | `http://10.0.2.2:8080` |

実機では PC の LAN 上の IP を指定してください。

```bash
flutter run --dart-define=API_BASE_URL=http://192.168.1.10:8080
```

開発用に http 接続を許可しています（iOS・macOS: `NSAllowsLocalNetworking` でローカルネットワークだけ、Android: debug/profile ビルドだけ `usesCleartextTraffic`）。release ビルドでは https の接続先を指定してください（Android の release は http に繋がりません）。

```bash
flutter build apk --release --dart-define=API_BASE_URL=https://api.example.com
```

## macOS アプリ（デスクトップ）

iOS と同じ画面・機能（家族機能を含む）が Mac のウィンドウアプリとして動きます。backend を起動してから:

```bash
flutter run -d macos                                   # 開発（ホットリロードあり）
flutter build macos --debug                            # .app を作る
open build/macos/Build/Products/Debug/FridgeStock.app  # 起動
```

- 接続先は既定で `http://localhost:8080`。別の PC の backend に繋ぐときは `--dart-define=API_BASE_URL=...`
- App Sandbox が有効なので、通信のために `macos/Runner/DebugProfile.entitlements`・`Release.entitlements` に `com.apple.security.network.client` を入れてある（消すと backend に繋がらない）
- 参加情報（トークン）はサンドボックス内 `~/Library/Containers/com.fridgestock.fridgestock/` に保存され、アプリを終了しても参加したまま。iOS/Android とは別の端末として扱われる
- ウィンドウは初期 520×760、最小 360×520（`macos/Runner/MainFlutterWindow.swift`）。広げても中身は最大幅 720 で中央に寄せる（`lib/main.dart` の `maxContentWidth`）
- ビルドには Xcode と CocoaPods が必要。`build/` を iCloud 外へのシンボリックリンクにしておく理由は下の「注意」と同じ（macOS ビルドも同じ `build/` に出る）

## テスト

```bash
flutter analyze
flutter test
```

画面の通し確認（動いている backend を使う。確認用の家族は最後に自動で削除）:

```bash
flutter test integration_test/screens_test.dart -d macos --dart-define=PHASE=1
flutter test integration_test/screens_test.dart -d macos --dart-define=PHASE=2   # 再起動後の確認と後片付け
```

結果は `CHECK` の行、スクリーンショットは `SHOT` の行のパスに出ます（アプリ自身が書き出すので画面収録の権限は不要）。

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

## Android の準備（macOS・Android Studio なし）

```bash
brew install openjdk@21
brew install --cask android-commandlinetools
export JAVA_HOME=/opt/homebrew/opt/openjdk@21/libexec/openjdk.jdk/Contents/Home
SDK=$HOME/Library/Android/sdk
SM=/opt/homebrew/share/android-commandlinetools/cmdline-tools/latest/bin/sdkmanager
$SM --sdk_root=$SDK --licenses     # 規約を読んで y で同意
$SM --sdk_root=$SDK "platform-tools" "emulator" "platforms;android-36" "build-tools;37.0.0" \
    "system-images;android-36;google_apis;arm64-v8a" "cmdline-tools;latest"
flutter config --android-sdk $SDK --jdk-dir $JAVA_HOME

# エミュレータ（Pixel 8 / Android 16）
echo no | $SDK/cmdline-tools/latest/bin/avdmanager create avd -n FridgeStock_Pixel \
    -k "system-images;android-36;google_apis;arm64-v8a" -d pixel_8
$SDK/emulator/emulator -avd FridgeStock_Pixel
```

その後 `flutter run`（エミュレータからは `http://10.0.2.2:8080` で backend に接続）。

## 注意

- **iCloud 同期フォルダでの iOS / macOS ビルド**: `Documents` が iCloud 同期下にあると、ビルド成果物に拡張属性が付いて codesign が失敗する（"resource fork, Finder information, or similar detritus not allowed"）。そのため `build/` は `~/Library/Caches/FridgeStock/mobile-build` へのシンボリックリンクにしてある。
