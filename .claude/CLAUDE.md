# Coding Guidelines

- `$logInfo` 等の TH スプライスを使うモジュールには
  `{-# LANGUAGE TemplateHaskell #-}` が必要。無いと `$` 演算子として解釈され、原因の分かりにくいパースエラーになる
- `ClassyPrelude` は `stderr`/`formatTime` 等を再エクスポートする一方 `unsafePerformIO` は
  しない。追加した import が "redundant" 警告になったら再エクスポート済みを疑う
- 利用者は赤緑系の色覚特性（P型/D型）がある。グラフの系列色・背景 tint・スコア色など、
  色で意味を区別する箇所を追加・変更するときは、赤/緑の対比で区別させない。
  - 良い / 悪いは `--good`（青 `#5598e7`）/ `--bad`（オレンジ `#e8743b`）、系列は
    `SERIES_*`（`static/charts/common.js`）など検証済みの色を優先して使う
  - 新しい色を足すときは、区別すべき色を `node scripts/cvd-check.mjs name=#rrggbbaa ...` に
    渡し（カード面 `#1a1d27` への alpha 合成と Machado (2009) の P型/D型 シミュレーションを行う。
    背景 tint なら無着色の `plain=#1a1d27` も含める）、全組の ΔE が 10 以上あることを確認する。
    確認した旨と値を定義の横にコメントで残す（`SERIES_*` や `--good` のコメントに倣う）
  - 程度の強い区分には、色に加えてツールチップの文言やパターンなど色以外の手がかりも付ける

## Build / Test

- ビルドエラーの抽出: `stack build 2>&1 | grep -E '^\S+\.hs:[0-9]+:[0-9]+: error' -A 12`
  （`tail` だと Cabal のフッタと警告に埋もれて見えない）
- 手動起動には `SECRET_KEY` が必須（未設定だと起動時 error）。認証が要る動作確認では
  `APP_PASSWORD` に bcrypt ハッシュを渡す。`.env` の値はハッシュなのでログインには使えない。
  検証用途なら `config/test-settings.yml` のハッシュ（平文は `test-password`）を流用するのが
  速い。新規生成は README.md の手順で（python の `bcrypt` モジュールは入っていない）
- 動作確認は本番 `oura.db` を避け、`YESOD_SQLITE_DATABASE` に複製を指定する
- `static/*` と `index.html` は `Cache-Control: no-cache` で配信している
  （`StaticETag.revalidatingStatic`）ので、サーバ稼働中に編集しても、ブランチを切り替えても
  通常リロードで反映される。ETag はファイルの mtime とサイズが変わるたびに中身から計算し直す。
  yesod-static の `static` / `staticDevel` には戻さない（`staticDevel` は mtime の基準を
  初回リクエスト時に取るため、起動後〜初回リクエストの間に変わったファイルを古い中身の
  ETag で配り、ブラウザに古いモジュールが固定される。2026-12-05 に実際に起きた）

