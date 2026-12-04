---
name: fridgestock-release
description: FridgeStock を本番向けにビルド・起動する（backend の本番設定、Web 管理画面と Flutter アプリの release ビルド、CORS と https の設定）。本番・公開・release ビルド・デプロイの準備を頼まれたときに使う。
---

# 本番向けビルドと本番設定

本番の要点: **外からは https だけ**、**CORS は許可するオリジンだけ**、**接続先は https の URL をビルド時に指定**。詳しくは `backend/README.md` の「本番で動かすとき」。

## 1. backend

```bash
cd backend && PATH=/opt/homebrew/opt/rustup/bin:$PATH cargo build --release
APP_ENV=production \
CORS_ALLOWED_ORIGINS=https://admin.example.com \
BIND_ADDR=127.0.0.1 \
DATABASE_URL=sqlite:///var/lib/fridgestock/fridgestock.db \
./target/release/fridgestock-backend
```

- `APP_ENV=production` では `CORS_ALLOWED_ORIGINS` に https のオリジンを列挙しないと起動しない（`*` も不可）。起動ログに `CORS: 許可するオリジン list=[...]` が出ることを確かめる
- オリジンは `https://ホスト[:ポート]` だけ（末尾の `/` やパスは付けない）。Web 管理画面と、Flutter Web を出すならそのオリジンを入れる。iOS/Android/macOS アプリはブラウザではないので CORS の対象外
- backend 自体は http。https は前段のリバースプロキシ（Caddy・nginx・ロードバランサー）で終端し、backend は `BIND_ADDR=127.0.0.1` で外から直接見えないようにする
- 既知の制限: プロキシの後ろでは接続元がすべてプロキシの IP になり、招待コードの回数制限が全員まとめての扱いになる（実 IP の取り出しは未対応）。本番前にユーザーに伝える
- 起動時に家族「既存の在庫」の招待コードがログに出る。本番 DB で不要ならユーザーと相談

### 本番設定の確かめ方（別ポート・使い捨て DB で）

```bash
APP_ENV=production PORT=18080 DATABASE_URL=sqlite://$TMPDIR/fs-check.db ./target/debug/fridgestock-backend   # エラーで止まれば OK
APP_ENV=production CORS_ALLOWED_ORIGINS=https://admin.example.com BIND_ADDR=127.0.0.1 PORT=18080 \
  DATABASE_URL=sqlite://$TMPDIR/fs-check.db ./target/debug/fridgestock-backend &
curl -si -X OPTIONS http://127.0.0.1:18080/api/items -H 'origin: https://admin.example.com' \
  -H 'access-control-request-method: GET' | grep -i access-control-allow-origin   # 返る
curl -si -X OPTIONS http://127.0.0.1:18080/api/items -H 'origin: http://localhost:5173' \
  -H 'access-control-request-method: GET' | grep -i access-control-allow-origin   # 返らない
```
確認後はそのプロセスを止め、使い捨て DB を消す。ユーザーが動かしている開発用の 8080 は触らない。

## 2. Web 管理画面

```bash
cd web && npm run lint && npm test
VITE_API_BASE_URL=https://api.example.com npm run build    # dist/ を配信
```
配信するオリジンを backend の `CORS_ALLOWED_ORIGINS` に入れる。

## 3. Flutter アプリ

接続先は必ず https で指定する（指定しないと localhost / 10.0.2.2 になり、本番では使えない）:

```bash
cd mobile && flutter analyze && flutter test
flutter build apk --release --dart-define=API_BASE_URL=https://api.example.com
flutter build ipa --release --dart-define=API_BASE_URL=https://api.example.com
flutter build macos --release --dart-define=API_BASE_URL=https://api.example.com
```

- Android: 平文の http は debug/profile ビルドだけ許可（`android/app/src/{debug,profile}/AndroidManifest.xml`）。release は `usesCleartextTraffic="false"`。確かめるなら `./gradlew :app:processReleaseMainManifest` 後に `build/app/intermediates/merged_manifest/release/.../AndroidManifest.xml` を見る
- iOS/macOS: `NSAllowsLocalNetworking` はローカルネットワークだけを許す設定で、インターネット上の http は通らない
- macOS: App Sandbox の `com.apple.security.network.client` が `Release.entitlements` に必要（入っている）
- 署名・ストア提出（証明書・プロビジョニング・Play Console）はユーザーのアカウント作業。手順を案内し、ユーザーにやってもらう
- iOS/macOS のビルドは `mobile/build` が iCloud 外へのリンクになっていること（`fridgestock-app-verify` スキル）
