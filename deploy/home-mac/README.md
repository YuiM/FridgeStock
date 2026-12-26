# 家族用サーバー（この Mac ＋ Tailscale）

家族のスマホから FridgeStock を使うための構成です。一般公開はしません。

```
家族の iPhone / Android ──(Tailscale の専用ネットワーク / https)──▶ この Mac の tailscale serve ──▶ 127.0.0.1:8090 fridgestock-backend
  （ブラウザ版 or Android アプリ）                                                              （API ＋ ブラウザ版の配信）
```

- iPhone はブラウザ版（Safari で開いて「ホーム画面に追加」）。App Store・Apple の開発者登録は不要
- Android はブラウザ版でも、APK を入れてもよい

- 開発用の backend（8080、`backend/fridgestock.db`）とは別物。DB は `~/Library/Application Support/FridgeStock/fridgestock.db`（iCloud 同期の外）
- サーバーは `127.0.0.1` でだけ待ち受けるので、同じ Wi-Fi の他の機器からも直接は見えない。外からは Tailscale に参加した端末だけが https で使える
- 毎日 4 時に DB をバックアップ（`backups/`、14 日分）

## 1. サーバーを常駐させる

```bash
./install.sh
```

backend を release ビルドしてコピーし、launchd に登録します（ログイン中は常に動き、落ちても自動で再起動）。backend を更新したときも同じコマンド。止めるときは `./uninstall.sh`（データは残る）。

- ログ: `~/Library/Logs/FridgeStock/server.log`、`backup.log`
- 状態: `curl http://127.0.0.1:8090/health`、`launchctl print gui/$(id -u)/com.fridgestock.server | grep state`
- すぐバックアップ: `launchctl kickstart gui/$(id -u)/com.fridgestock.backup`

### 2回目からの更新（自動）

`./auto-update.sh` が、main の最新を家族用サーバーに入れます。毎日の改善で、マージのあとに流します。

- 順番: main の最新を専用の写し（`~/Library/Caches/FridgeStock/deploy-src`）に取り出してビルド → DB の控え → 入れ替え → 動きの確認 → だめなら前の版（`previous/`）に戻す
- 写しでビルドするので、このフォルダの途中の変更やブランチは家族に届かない。ビルドに失敗しても、動いているサーバーには触らない
- 反映しないとき: DB の形を変える変更（`backend/migrations`）がある・main の CI が合格していない・前に失敗した中身のまま
- いま入っている版は `deployed-sha`、ログは `~/Library/Logs/FridgeStock/auto-update.log`
- **DB は戻さない**（その間に家族が入れた在庫が消えるため）。DB を戻すときは、`backups/` から人が行う
- 入れ替えの途中で強制終了したときは `updating` が残り、次に流したときに、まず前の版へ戻す
- `install.sh` を手で使ったときも、版は自動で記録され、`updating`・`failed-sha` の印は消える（コミットしていない変更があると「不明」になり、自動の反映は止まる）
- テスト: `./test-auto-update.sh`（仮のフォルダで動き、本物の家族用サーバーには触れない）

## 2. Mac を眠らせない

この Mac が眠っている・ふたが閉じている・ネットから外れている間は、家族は使えません。

- 電源につないでいる間はスリープしない（ユーザーが実行、パスワードが要る）:
  `sudo pmset -c sleep 0 disksleep 0`
  画面だけ消えるのは問題ありません
- ふたを閉じると眠ります（外部ディスプレイなしの場合）。開けたままにしておく
- 戻すとき: `sudo pmset -c sleep 1`

## 3. Tailscale でつなぐ（アカウント作成とログインはユーザーが行う）

1. この Mac に Tailscale を入れてログイン（https://tailscale.com/download または App Store。個人利用は無料）
2. 管理画面 https://login.tailscale.com/admin/dns で **MagicDNS** と **HTTPS Certificates** を有効にする
3. この Mac で https の公開を設定（tailnet の中だけに公開。インターネットには出ない）:
   ```bash
   tailscale serve --bg 8090
   tailscale serve status        # https://<mac>.<tailnet>.ts.net が表示される
   ```
   `zsh: command not found: tailscale` になるときは、アプリ同梱の CLI をフルパスで使う（自分のターミナルで実行する。Claude のシェルからは GUI が起動できず失敗する）:
   `/Applications/Tailscale.app/Contents/MacOS/Tailscale serve --bg 8090`
   HTTPS 証明書が無効だと、有効にするための URL が表示されて待つ。開いて有効にすると続きが進む
   この Mac のアドレスは `tailscale serve status` で確認できる（公開リポジトリなので README には書かない）
4. そのアドレスで入れ直す（CORS をそのアドレスに限定し、ブラウザ版もビルドして同じアドレスで配る）:
   ```bash
   FRIDGESTOCK_ORIGIN=https://<mac>.<tailnet>.ts.net ./install.sh
   ```
5. 家族のスマホにも Tailscale アプリ（App Store / Google Play）を入れ、同じ tailnet に参加してもらう（家族を招待するか、同じアカウントでログイン）

## 4. 家族のスマホで使う

### iPhone（ブラウザ版）
1. Tailscale アプリを開いて接続（オン）にする
2. Safari で `https://<mac>.<tailnet>.ts.net` を開く
3. 共有ボタン →「ホーム画面に追加」。以後はホーム画面の FridgeStock アイコンから開く（アドレスバーなしで表示される）

- アプリを更新したら（`install.sh` を実行したら）、次に開いたときに新しい版になる
- 使えないこと: スマホの通知（期限のお知らせ）。必要になったら Apple Developer Program（年 99 ドル）でアプリ版を配る
- Safari の「履歴とWebサイトデータを消去」をすると参加情報も消える。その場合は招待コードで参加し直す（在庫はサーバーにあるので消えない）

### Android（ブラウザ版）
Chrome で同じアドレスを開き、メニュー →「ホーム画面に追加」（または「アプリをインストール」）。

### Android（アプリ版）

```bash
FRIDGESTOCK_URL=https://<mac>.<tailnet>.ts.net ./build-android.sh
```

`~/Library/Application Support/FridgeStock/FridgeStock.apk` ができるので、USB ケーブル・Google ドライブ・メッセージなどでスマホに送って開き、「提供元不明のアプリ」を許可してインストール。

- 署名は開発用の鍵（Flutter の既定）。家族内で使う分には問題ないが、作り直したマシンで別の鍵になると上書きインストールできないので、APK は同じ Mac で作る
- 更新するときも同じ手順で上書きインストール（データはサーバー側にあるので消えない）

## 5. 使い始める

1. 自分のスマホ（または Mac 版）で「家族を作る」
2. 家族画面の招待コードを家族に伝え、それぞれのスマホで「招待コードで参加」

## 制限
- tailscale serve で公開している Mac 自身からは、そのアドレス（`https://<mac>...ts.net`）に繋がらない（macOS 版 Tailscale の仕様）。動作確認は別の端末から。この Mac での確認は `curl http://127.0.0.1:8090/health`

- 招待コードの回数制限は接続元 IP で数えるが、`tailscale serve` 経由では `X-Forwarded-For`（Tailscale が書く端末の IP）を使って端末ごとに数える（2026-12-24 の変更。反映前の版は家族全員まとめて）
- この Mac が使えない間は、アプリは「サーバーに接続できません」になる（データは消えない）
