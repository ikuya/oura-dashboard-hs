# oura-dashboard-hs

Oura Ring の生体データをローカルで閲覧するための Web ダッシュボード。
Oura Ring API v2 から取得したデータをローカルの SQLite に保存し、
静的フロントエンド (Chart.js) へ JSON API 経由で配信します。

> English version: [README.md](README.md)

## 機能

- 総合ダッシュボード: 睡眠・コンディション・アクティビティ・ストレス・血中酸素 (SpO2)・
  体温・心拍数・レジリエンス・VO2 Max・心血管年齢
- **睡眠段階** — 一晩のヒプノグラム（Deep / Light / REM / Awake を実時刻軸で表示、
  仮眠はタブで切替）と、選択期間の日別段階時間の積み上げ棒
- **就寝・起床** — 日ごとの就床〜起床を時刻軸の棒で表示。入眠時刻・仮眠マーカー・
  期間中央値つき
- **睡眠負債・規則性** — 1 晩の目標（既定 7.5 時間、チャート上で変更可）に対する
  不足の直近 14 日の累計と、就寝・起床時刻の標準偏差（7 / 14 日）
- **夜間 HRV・心拍** — 夜ごとの平均 HRV・最低心拍・平均心拍（呼吸数はツールチップ）。
  ヒプノグラムには 5 分刻みの HRV・心拍カーブを重ねて表示
- **個人ベースライン** — 各カードに直前 28 日平均との差を表示し、日次チャートには
  7 日移動平均を破線で表示
- **体調の早期警告** — 体温偏差・夜間 HRV・最低心拍・呼吸数のうち 2 つ以上が、直前 28 日から
  好ましくない向きに 1.5σ 以上外れた日を、ヘッダー下のバナーとチャートの帯で示し、
  アドバイスにも渡す。診断ではなく「いつもと違う」の通知
- 差分同期（ローカル未保存の日付のみを取得）
- **アドバイス** — 直近14日間を `claude` CLI で分析し、日本語または英語の健康サマリーを表示
  （ヘッダーの JA/EN ボタンで、レポートとアドバイス画面の言語を切り替え）。
  結果は DB に保存され、後から閲覧可能。前回のアドバイスを渡して前回からの変化も書かせ、
  見出しには期間平均スコアと前回の期間との差を表示。期間前 28 日のベースライン、直近 3 か月の
  月次平均、早期警告も渡すので「いつもと比べて」の指摘ができる。レポート（生成直後・履歴とも）の
  下で追加の質問ができ、質問と回答はそのレポートに紐付けて保存される。
  cron による定期実行も可能（「定期アドバイス」参照）
- **パスワード保護** — セッションベース。パスワードは bcrypt ハッシュとして
  `APP_PASSWORD` に保存
- 完全ローカル動作: Oura API と Claude CLI 以外の外部サービスに依存しません

## セットアップ

[Stack](https://get.haskellstack.org/) が必要です。初回ビルドでは GHC 9.10.3
(`stack.yaml` の `lts-24.50` に対応) のダウンロードと依存ツリー全体のコンパイルが
走るため相当な時間がかかります。2回目以降は高速です。

```bash
stack build
```

プロジェクトディレクトリに `.env` を作成します:

```bash
echo "OURA_TOKEN=your_token_here" > .env
echo "SECRET_KEY=$(python3 -c 'import secrets; print(secrets.token_hex(32))')" >> .env
```

`APP_PASSWORD` にはパスワードの **bcrypt** ハッシュを設定します。同梱の依存パッケージで
生成できます:

```bash
cat > /tmp/genhash.hs <<'EOF'
import Crypto.BCrypt
import Data.ByteString.Char8 (pack, unpack)
import System.Environment (getArgs)
main = do
    [pw] <- getArgs
    hashPasswordUsingPolicy slowerBcryptHashingPolicy (pack pw)
        >>= putStrLn . maybe "FAIL" unpack
EOF
stack runghc --package bcrypt -- /tmp/genhash.hs 'your_password'
```

（`runghc` はスクリプトファイルを要求します。標準入力からプログラムを読みません）

生成した値は **シングルクォートで囲んで** `.env` に追記してください。bcrypt ハッシュには
`$` が含まれるため、クォートしないと dotenv パーサが変数展開とみなし、起動時に
クラッシュします:

```
APP_PASSWORD='$2y$14$....'
```

## Oura アクセストークンの取得

1. https://cloud.ouraring.com/personal-access-tokens にアクセス（ログインが必要）
2. Personal Access Token を新規作成し、`OURA_TOKEN` に設定します

> API の利用には有効な Oura Membership が必要です。

## 起動

```bash
stack exec oura-dashboard-hs
```

http://localhost:3000 を開きます（ポートは `YESOD_PORT` で変更可能）。DB のパスは
既定で `oura.db` です（`YESOD_SQLITE_DATABASE` で変更可能）。

未認証のアクセスには `/login` の中立的なサインイン画面だけを返します。`/` はそこへ
リダイレクトし、`/static/*` は 404 になります。HTTPS で配信するようになったら
`YESOD_SECURE_COOKIES=true` でセッション Cookie に Secure を付け、HSTS を送ります
（平文 HTTP で有効にすると Cookie が返送されずログインできなくなります）。

起動時に DB のマイグレーションが走り、以前からの `oura.db` には `sleep_periods`
テーブルが追加されます。中身は空なので、次の同期でバックフィルされるまで睡眠段階の
チャートは空のままです（全履歴で約4,000レコード、1分かかりません）。Oura アプリで
記録したタグ・ワークアウト・セッションを入れる `oura_events` テーブルも同様に、次の同期で埋まります。

開発時は `stack exec -- yesod devel` で自動リロードが有効になります。

## インターネットに公開する（リバースプロキシ / Cloudflare Tunnel）

外部から使うには、TLS を終端するリバースプロキシか、Cloudflare Tunnel などのトンネルを
前段に置きます。アプリは平文 HTTP で待ち受けたままで、プロキシがそこへ転送します。
`cloudflared` なら、ingress に規則を追加し（最後の catch-all 規則より前に置く）、
DNS を登録します。

```yaml
# /etc/cloudflared/config.yml
ingress:
  - hostname: dashboard.example.com
    service: http://127.0.0.1:3000   # YESOD_PORT に合わせる
```

```bash
cloudflared tunnel route dns <トンネルID> dashboard.example.com
sudo systemctl restart cloudflared
```

転送先は `localhost` ではなく `127.0.0.1` にしてください。アプリは IPv4 でしか待ち受けず
（`YESOD_HOST` の既定は `*4`）、`localhost` が `::1` に解決されると「connection refused」になります。

そのうえで `.env` に次の 2 行を追加し、アプリを再起動します。

```
YESOD_IP_FROM_HEADER=true
YESOD_SECURE_COOKIES=true
```

- `YESOD_IP_FROM_HEADER` — プロキシの背後では全リクエストが `127.0.0.1` から来るため、
  ログインの試行回数制限が全員分まとめて数えられ、攻撃者の失敗で自分もロックアウトされ
  かねません。有効にすると、`X-Forwarded-For` の最後の値（プロキシが付けた値。それより前は
  クライアントが偽装できる）で接続元ごとに数えます。このヘッダを付けるプロキシが前段に
  ある場合だけ有効にし、アプリに信頼できないホストから直接届かないようにしてください
  （`YESOD_HOST=127.0.0.1` やファイアウォールなど）。直接つながるクライアントはヘッダを
  偽装して制限を回避できます。
- `YESOD_SECURE_COOKIES` — セッション Cookie に Secure を付け、HSTS を送ります。有効にすると、
  平文の `http://`（LAN からなど）ではログインできなくなるので、`https://` のアドレスを使います。

Cloudflare は TLS を終端するため、通信内容を見られます。このダッシュボードは健康データを
表示するので、アプリ自身のサインインの手前にもう一段置きたい場合は Cloudflare Access も
検討してください。

## systemd で常駐させる

`systemd/oura-dashboard.service` は Web サーバーをシステムユニットとして
（ユーザー `if`、このディレクトリで）起動し、クラッシュ時の再起動とブート時の
自動起動を行います。従来の cron の `@reboot run_oura_dashboard.sh` を置き換える
もので、スクリプトは手動起動用に残しています。ユーザー名やパスが異なる場合は
`User=` と各パスを書き換えてください。

```bash
stack build
crontab -e                          # @reboot run_oura_dashboard.sh の行があれば削除
pkill -f 'bin/oura-dashboard-hs'    # nohup で起動中のプロセスを停止（ポート 3000 を空ける）
sudo cp systemd/oura-dashboard.service /etc/systemd/system/
sudo systemctl daemon-reload
sudo systemctl enable --now oura-dashboard
```

ユニットは `stack exec` で起動するため、`stack build` 後は再起動するだけで新しい
バイナリが使われます。Advice が `claude` CLI を見つけられるよう、`PATH` に
`~/.local/bin` を含めています。

```bash
systemctl status oura-dashboard
sudo systemctl restart oura-dashboard
journalctl -u oura-dashboard -f     # アプリログとリクエストログ
```

ユニットでは `LOG_FILE` / `ACCESS_LOG_FILE` を設定しないため、ログはすべて
`log/` ではなく journal に出力されます。

## 日次自動同期

`oura-daily-sync` 実行ファイルは差分同期を行い、直近7日以内の欠損日を埋めます:

```bash
stack exec oura-daily-sync
```

`run_daily_sync.sh` を cron に登録して運用します（日中の心拍データを最新に保つため、
1日に数回実行する想定です）。

### DB バックアップ

`oura-daily-sync` は同期の後、SQLite の `VACUUM INTO` で DB を `BACKUP_DIR` に
`oura-YYYY-MM-DD.db` として複製します。同じ日の 2 回目以降はその日の複製を置き換え、
新しい順に `BACKUP_KEEP` 個（既定 14）だけを残します（ディレクトリ内の他のファイルには
触れません）。Web サーバの書き込み中でも整合した複製になります。バックアップに失敗すると
ログに出して終了コード 1 になりますが、同期は止めません。

`BACKUP_DIR` は既定で未設定（バックアップしない）で、`run_daily_sync.sh` が `backup/` を
指定します。Oura から再取得できない Advice 履歴を守るのが目的です。

#### Google Drive への暗号化オフサイトコピー

マシンの外に出すのは Advice 履歴（`advice_history` と `advice_followups`）だけです。
それ以外は Oura から再取得できるためです。`OFFSITE_REMOTE` を設定すると、
`run_daily_sync.sh` が最新の `backup/oura-*.db` から、他のテーブルをすべて削った複製を
`offsite/advice-YYYY-MM-DD.db` に作り、[rclone](https://rclone.org/) でアップロードします。
未設定ならアップロードしません。Google Drive のリモートの上に `crypt` リモートを重ね、
ファイル名と中身をマシンの外に出る前に暗号化します。初回のセットアップ:

```bash
sudo apt install rclone
rclone config    # 1) リモート "gdrive" を作る: type drive, scope drive.file
                 # 2) リモート "gdrive-crypt" を作る: type crypt,
                 #    remote = gdrive:oura-backup, ファイル名も暗号化する
```

ブラウザのない Pi では、Drive の OAuth 認証をブラウザのあるマシンで
`rclone authorize "drive"` を実行して済ませます。続いて crontab（`crontab -e`）で、
スクリプトにリモート名を渡します。cron はシェルの環境変数を引き継がないので、
ターミナルで `export` しても効きません。

```
0 9,11,17,23 * * * OFFSITE_REMOTE=gdrive-crypt: /home/if/work/oura-dashboard-hs/run_daily_sync.sh
```

結果は `log/oura-daily-sync.stdio.log` の `offsite:` で始まる行で確認できます。
`run_advice.sh` が保存したアドバイスは、次の同期の実行で Drive に届きます。
毎回の複製に Advice 履歴がすべて入っており、Drive 上のファイルは一切削除しないので、
過去の分析結果はすべて残ります（1 日あたり約 0.4 MB。容量が気になったら手で古い
ファイルを消してください）。14 日より古い `offsite/` 内のコピーだけは削除します。
アップロードが `backup/` に触れることはありません。**crypt のパスワードと salt
（`rclone config show`）は、このマシン以外の場所にも控えてください。** 失くすと
アップロードしたコピーを復号できません。

ディスクごと失った場合は、`rclone copy gdrive-crypt: ./offsite` で最新のコピーを取り戻し、
アプリを一度起動して空の DB を作らせ、止めてから Advice を取り込みます。

```bash
python3 -I -c 'import sqlite3; c = sqlite3.connect("oura.db"); \
  c.execute("ATTACH ? AS a", ("offsite/advice-YYYY-MM-DD.db",)); \
  [c.execute(f"INSERT INTO {t} SELECT * FROM a.{t}") for t in ("advice_history", "advice_followups")]; \
  c.commit()'
```

その後 Sync を押して、残りを Oura から取り直します。ローカルの全体コピーから復元する
場合は、下の手順を使います。

復元するときは、cron の同期・アドバイスの時刻を避けて、プロジェクトのディレクトリで
次を実行します。

```bash
sudo systemctl stop oura-dashboard
mkdir -p restore-aside                       # 確認できるまで元のファイルを残す
mv oura.db oura.db-wal oura.db-shm restore-aside/ 2>/dev/null
cp backup/oura-YYYY-MM-DD.db oura.db
python3 -c 'import sqlite3; c = sqlite3.connect("oura.db"); \
  print(c.execute("pragma integrity_check").fetchone()[0], \
        c.execute("select count(*) from advice_history").fetchone()[0], "advices")'
sudo systemctl start oura-dashboard
```

`-wal` と `-shm` は元の DB のものなので、復元した DB の横に残してはいけません。
ログインして Advice History のカレンダーを確認し、Sync を押してバックアップ以降の分を
取り直してから、`restore-aside/` を削除します。バックアップ後に保存されたアドバイスは
失われます。

## 定期アドバイス

`oura-advice` 実行ファイルは、Advice ボタンと同じ直近14日間でアドバイスを生成し、
履歴に保存します。データが無い場合や `claude` CLI が失敗した場合は exit 1 で終了します:

```bash
stack exec oura-advice
```

`run_advice.sh` を cron に登録して運用します。前夜の睡眠が含まれるよう、朝の同期の
後に実行します。月・水・金に実行する例:

```
0 11,17,23 * * * /home/YOUR_USER/work/oura-dashboard-hs/run_daily_sync.sh
30 11 * * 1,3,5  /home/YOUR_USER/work/oura-dashboard-hs/run_advice.sh
```

失敗してもログに残るだけなので、最新のアドバイスが 4 日より古くなるとダッシュボードの
ヘッダー下に警告を出します（`static/helpers.js` の `ADVICE_STALE_DAYS`。この例の週末の間隔に
合わせた値）。アドバイスが 1 件も無いときは何も出しません。

定期アドバイスは `ADVICE_LANGUAGE`（`ja`（既定）または `en`）の言語で書かれます。
`.env` か環境変数で指定します。Web からの依頼が言語を指定しなかった場合の既定値も兼ねます。

## 言語の追加

アドバイスのレポートとアドバイス関連の UI（確認ダイアログ、レポートのモーダル、履歴
カレンダー）は日本語と英語に対応しています。それ以外のダッシュボードは英語のみです。
他の言語を追加する場合は、次の手順で行ってください（例はフランス語 `fr`）。

1. **`src/Language.hs`** — コンストラクタと ISO 639-1 コードを追加します:

   ```haskell
   data Language = Ja | En | Fr
   ...
   languageCode Fr = "fr"
   ```

   `allLanguages` と `parseLanguage` は `Enum`/`Bounded` から導出されるので、ここまでで
   `ADVICE_LANGUAGE=fr` と `POST /api/advice` の `{"lang": "fr"}` が受け付けられます
   （`fr-CA` のような地域サブタグは無視されます）。

2. **`src/Advice.hs`** — `adviceStrings Fr` を追加します。プロンプト本体は全言語共通の
   英語なので翻訳は不要で、言語ごとに変わるのは次のフィールドだけです:
   - `languageName` — 言語名を**英語で**（`"French"`）。プロンプト中で
     "Write the entire report in French" のように使われます。
   - `headingStatus`・`headingChanges`・`headingWatch`・`headingAdvice` — レポートの
     見出し。追加する言語で書きます。先頭の絵文字は他の言語と揃えてください。
   - `nothingNotable` — 「注目ポイント」に指摘が無いときの文言。追加する言語で書きます。

   言語ごとの関数で新しいコンストラクタが漏れていると `stack build` がパターン網羅の
   警告を出す（`-Wall`）ので、警告なくビルドできればサーバ側の漏れはありません。

3. **`static/i18n.js`** — アドバイス UI:
   - `LANGS` に `"fr"` を追加します。ヘッダーのトグルは `LANGS` の順に切り替わります。
   - `MESSAGES` に `en` と同じキーをすべて持つ `fr: { ... }` を追加します。欠けたキーは
     英語にフォールバックするので部分的な翻訳でも動きますが、表示が混在します。
     `{start}`・`{message}` などのプレースホルダはそのまま残してください。
   - `lang.button` はトグルのラベル（`"FR"`）、`lang.title` はツールチップで、次に
     クリックしたときの切り替え先の言語を示します。3 言語目を足すと順序は
     ja → en → fr → ja になるので、`ja` と `en` のツールチップも更新してください。
   - `browserLang()` は日本語しか判定しません。閲覧者がまだ言語を選んでいないとき、
     ブラウザの言語設定が新しい言語なら最初からその言語になるよう拡張してください。
   - 履歴カレンダーの月・曜日名と保存日時は言語コードを渡した `Intl` が生成するので、
     翻訳は不要です。

4. **テスト** — `test/LanguageSpec.hs` は未対応コードの例に `fr` を使っているので、
   追加しなかったコードに差し替えます。`allLanguages` を回すテストは新しい言語も自動で
   対象になります。`stack test` を実行してください。

5. **ドキュメント** — `config/settings.yml` の `advice-language` のコメントと、
   README.md・この README_ja.md（機能・定期アドバイス）に新しいコードを追記します。

動作確認は、ビルドしてサーバを再起動し、トグルを新しい言語に切り替えて Advice を
実行します。確認ダイアログ・読み込み中の表示・レポートがすべてその言語になっていれば
成功です。保存済みのアドバイスは書かれたときの言語のままで、別の言語の前回アドバイスを
引き継ぐ新しいレポートも、新しい言語で書かれます。

## ログ

`LOG_FILE` を設定するとファイルに出力します。未設定の場合は stdout に出力します
（既定値。開発時はこちらが便利です）:

```bash
LOG_FILE=$PWD/log/oura-dashboard.log stack exec oura-dashboard-hs
```

`run_oura_dashboard.sh`・`run_daily_sync.sh`・`run_advice.sh` では、それぞれ
`log/oura-dashboard.log`・`log/oura-daily-sync.log`・`log/oura-advice.log` が
自動的に設定されます。
各プロセスは独自のバッファ付きハンドルを保持するため、複数のプロセスで同一ファイルを
共有してはいけません。アプリ自身が記録できない起動時のクラッシュ等は、対応する
`*.stdio.log` に出力されます。ログファイルを開けない場合は、stderr に警告を出して
stdout にフォールバックし、起動は継続します。

Info 以上が記録されます。Debug を出すには `YESOD_SHOULD_LOG_ALL=true` が必要です。
各行の先頭にはローカル時刻のタイムスタンプが付きます:

```
2026-07-20 00:59:30 [Info] sync start: through 2026-07-20, ...
2026-07-20 00:59:31 [Warn] GET /v2/usercollection/daily_sleep returned HTTP 401
```

リクエストログ行は wai-logger の Apache 形式のままで、独自のタイムスタンプを持ちます。
上記のアプリログとは日時形式が異なるため、`ACCESS_LOG_FILE` を設定すると
リクエストログを別ファイルに分離できます:

```
127.0.0.1 - - [20/Jul/2026:17:24:00 +0900] "GET / HTTP/1.1" 200 - "" "curl/8.21.0"
```

`run_oura_dashboard.sh` では `log/oura-dashboard.access.log` が自動的に設定されます。
`ACCESS_LOG_FILE` を未設定にすると、従来通り `LOG_FILE` に合流します。

### ローテーション

ローテーションは `logrotate` に任せます。Yesod のロガーと WAI のリクエストロガーは
どちらも `LoggerSet` を要求するため、fast-logger のローテーション付きロガー型は
ここでは使えません。`/etc/logrotate.d/oura-dashboard` を作成します:

```
/home/YOUR_USER/work/oura-dashboard-hs/log/*.log {
    size 10M
    rotate 5
    missingok
    notifempty
    compress
    delaycompress
    copytruncate
}
```

`copytruncate` は必須です。アプリがファイルを開いたまま保持するため、logrotate は
リネームではなくその場で切り詰める必要があります。確認方法:

```bash
sudo logrotate -d /etc/logrotate.d/oura-dashboard   # ドライラン
sudo logrotate -f /etc/logrotate.d/oura-dashboard   # 強制ローテーション
```

## テスト

```bash
stack test
node --test test/js/*.test.mjs   # フロントの純粋な計算
```

## ディレクトリ構成

```
config/models.persistentmodels   Persistent モデル。既存 oura.db スキーマ + sleep_periods / oura_events
config/routes.yesodroutes         ルート定義
config/settings.yml               設定（シークレットは .env から取得）
src/Db.hs                         SQLite のクエリ/upsert 層
src/Oura.hs                       Oura Ring API v2 クライアント（取得関数のレコード）
src/Sync.hs                       差分同期ロジック
src/Advice.hs                     アドバイスのジョブ状態管理 + claude CLI ワーカー
src/Language.hs                   アドバイスの出力言語
src/DailySync.hs                  日次同期 CLI (cron)
src/Backup.hs                     日次 DB バックアップ (VACUUM INTO・世代管理)
src/ScheduledAdvice.hs            定期アドバイス CLI (cron)
src/Logging.hs                    ログ出力先の設定 (LOG_FILE、stdout フォールバック)
src/Foundation.hs                 アプリ基盤、ルート単位の認可、CSRF、セッション Cookie
src/LoginThrottle.hs              ログインフォームの IP 単位ブルートフォース対策
src/Handler/Auth.hs               ログイン画面 (/login) とログアウト
src/Handler/Api.hs                metrics/heartrate/sleep_periods/events/sync ハンドラ
src/Handler/Advice.hs             アドバイス用エンドポイント
src/Handler/Home.hs               static/index.html の配信
app/main.hs                       Web サーバのエントリポイント
static/                           フロントエンド (index.html, *.js, style.css。i18n.js にアドバイス画面の ja/en 文言)
```

## ライセンス

MIT License です。詳細は [LICENSE](LICENSE) を参照してください。
