# oura-dashboard-hs

A local web dashboard for Oura Ring biometric data. Fetches data from
the Oura Ring API v2 into a local SQLite database and serves a static
frontend (Chart.js) over a JSON API.

> 日本語版: [README_ja.md](README_ja.md)

## Features

- Overview dashboard: Sleep, Readiness, Activity, Stress, SpO2, Temperature,
  Heart Rate, Resilience, VO2 Max, Cardiovascular Age
- **Sleep stages** — a hypnogram of one night (Deep / Light / REM / Awake
  against the clock, with naps selectable) plus per-day stage totals across the
  selected range
- **Bedtime / wake** — per-day bars from bedtime to wake on a clock axis, with
  sleep onset, nap markers and range medians
- **Sleep debt & regularity** — the shortfall against a nightly target (7.5 h by
  default, adjustable on the chart) summed over 14 days, and the spread (SD) of
  bedtime and wake over 7 / 14 days
- **Nightly HRV & heart rate** — per-night average HRV, lowest and average heart
  rate (respiratory rate in the tooltip), and the 5-minute HRV / heart rate
  curves overlaid on the hypnogram
- **Personal baselines** — each card shows how the latest value compares with
  the 28 days before it, and the daily charts carry a dashed 7-day moving average
- **Early warning** — flags the days when two or more of temperature deviation,
  nightly HRV, lowest heart rate and respiratory rate move 1.5 SD or more the
  unwelcome way from the 28 days before: a banner under the header and shaded
  days on the charts, and the advice is told about them. A "different from
  usual" notice, not a diagnosis
- Incremental sync (only fetches dates not yet stored locally)
- **Advice** — analyzes the last 14 days with the `claude` CLI and shows a
  health summary in Japanese or English (the JA/EN toggle in the header picks
  the language of the report and of the advice screens); saved to the DB and
  browsable. Each run is given the
  previous advice and reports what changed since, and the report is headed by
  its period's average scores against the previous one's. The data also carries
  the 28-day baseline before the period, the last three months' monthly means
  and the early warnings, so the report can say what is unusual for you.
  Follow-up questions can be asked under a report (current or saved); the
  answers are saved with it. Can also run on a schedule from cron (see
  Scheduled Advice)
- **Password protection** — session-based, password stored as a bcrypt hash in
  `APP_PASSWORD`
- Fully local: no external services beyond the Oura API and Claude CLI

## Setup

Requires [Stack](https://get.haskellstack.org/). The first build downloads GHC
9.10.3 (per `stack.yaml`'s `lts-24.50`) and compiles the dependency tree — this
takes a while; subsequent builds are fast.

```bash
stack build
```

Create a `.env` in the project directory:

```bash
echo "OURA_TOKEN=your_token_here" > .env
echo "SECRET_KEY=$(python3 -c 'import secrets; print(secrets.token_hex(32))')" >> .env
```

Set `APP_PASSWORD` to a **bcrypt** hash of your password. Generate one with the
bundled dependency:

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

(`runghc` needs a script file; it does not read the program from stdin.)

Then add it to `.env` **in single quotes** (bcrypt hashes contain `$`, which the
dotenv parser would otherwise treat as variable interpolation and crash at
startup):

```
APP_PASSWORD='$2y$14$....'
```

### Time zone

`TIMEZONE` (an IANA name, default `Asia/Tokyo`) is the zone the app counts its
days in. It decides "today" for the web and for the cron jobs alike, the day
each heart rate sample is filed under (so the 1-day heart rate view runs from
midnight to midnight), and the day an advice counts as saved on in the history.
Daylight saving time is followed.

The daily scores and sleep periods keep the day Oura gives them, which is the
date where you were. Sleep times are shown as the clock where you slept, so a
night abroad still reads 23:06 after you come home. The heart rate chart uses
the browser's clock, because the heart rate API sends UTC timestamps without
the offset of where they were recorded.

Set it to where you live and leave it there while travelling. If you do change
it, the next start of the web server or `oura-daily-sync` re-files the stored
heart rate under the new zone's days (a few seconds for millions of rows); the
zone they are filed in is kept in the `app_meta` table.

## Getting an Oura Access Token

1. Visit https://cloud.ouraring.com/personal-access-tokens (login required)
2. Create a new Personal Access Token and copy it into `OURA_TOKEN`.

> API access requires an active Oura Membership.

## Running

```bash
stack exec oura-dashboard-hs
```

Then open http://localhost:3000 (override with `YESOD_PORT`). The database path
defaults to `oura.db` (override with `YESOD_SQLITE_DATABASE`).

Unauthenticated visitors only get a neutral sign-in page at `/login`; `/` redirects
there and `/static/*` answers 404. Once the site is served over HTTPS, set
`YESOD_SECURE_COOKIES=true` to mark the session cookie Secure and send HSTS (leave
it off over plain HTTP, or the browser never sends the cookie back).

Startup migrates the database, which on an older `oura.db` adds the
`sleep_periods` table. It starts empty, so the sleep stage charts stay blank
until the next sync backfills them (the full history is ~4,000 records and takes
well under a minute). Likewise the `oura_events` table (tags, workouts and
sessions logged in the Oura app) fills on the next sync.

During development, `stack exec -- yesod devel` gives auto-reload.

## Serving over the internet (reverse proxy / Cloudflare Tunnel)

To reach the dashboard from outside, put it behind a TLS-terminating reverse proxy
or a tunnel such as Cloudflare Tunnel. The app keeps listening on plain HTTP; the
proxy forwards to it. With `cloudflared`, add an ingress rule (before the final
catch-all rule) and a DNS route:

```yaml
# /etc/cloudflared/config.yml
ingress:
  - hostname: dashboard.example.com
    service: http://127.0.0.1:3000   # your YESOD_PORT
```

```bash
cloudflared tunnel route dns <tunnel-id> dashboard.example.com
sudo systemctl restart cloudflared
```

Use `127.0.0.1`, not `localhost`: the app binds IPv4 only (`YESOD_HOST` defaults to
`*4`), and `localhost` may resolve to `::1`, giving "connection refused".

Then set these two in `.env` and restart the app:

```
YESOD_IP_FROM_HEADER=true
YESOD_SECURE_COOKIES=true
```

- `YESOD_IP_FROM_HEADER` — behind a proxy every request arrives from `127.0.0.1`,
  so the login throttle would count all visitors together: an attacker's failed
  attempts could lock you out too. With this on, failures are counted per client,
  using the last `X-Forwarded-For` hop (the one the proxy appended; earlier hops are
  client-supplied and can be forged). Enable it only when a proxy that sets this
  header is in front of the app, and make sure the app is not directly reachable
  from untrusted hosts (e.g. `YESOD_HOST=127.0.0.1` or a firewall), since a direct
  client could forge the header and sidestep the throttle.
- `YESOD_SECURE_COOKIES` — marks the session cookie Secure and sends HSTS. With it
  on, signing in over plain `http://` (e.g. from the LAN) stops working, so use the
  `https://` address.

Cloudflare terminates TLS, so it can see the traffic. The dashboard shows health
data; for an extra layer in front of the app's own sign-in, consider Cloudflare
Access.

## Running as a systemd service

`systemd/oura-dashboard.service` runs the web server as a system unit (as user
`if`, from this directory), restarts it if it crashes, and starts it at boot.
It replaces the old `@reboot run_oura_dashboard.sh` cron entry; the script stays
for manual runs. Edit `User=` and the paths if your user or checkout differ.

```bash
stack build
crontab -e                          # remove the @reboot run_oura_dashboard.sh line, if any
pkill -f 'bin/oura-dashboard-hs'    # stop a nohup-started instance (frees port 3000)
sudo cp systemd/oura-dashboard.service /etc/systemd/system/
sudo systemctl daemon-reload
sudo systemctl enable --now oura-dashboard
```

The unit runs `stack exec`, so after a `stack build` a restart picks up the new
binary. Its `PATH` includes `~/.local/bin` so Advice can find the `claude` CLI.

```bash
systemctl status oura-dashboard
sudo systemctl restart oura-dashboard
journalctl -u oura-dashboard -f     # app and request logs
```

The unit leaves `LOG_FILE` / `ACCESS_LOG_FILE` unset, so all logging goes to the
journal rather than `log/`.

## Daily Automatic Sync

The `oura-daily-sync` executable runs an incremental sync and backfills missing
days within the last 7 days:

```bash
stack exec oura-daily-sync
```

Wire it into cron via `run_daily_sync.sh` (runs a few times a day so intraday
heart-rate data stays current).

### Database backups

After each sync, `oura-daily-sync` copies the database into `BACKUP_DIR` with
SQLite's `VACUUM INTO`, as `oura-YYYY-MM-DD.db`. Later runs on the same day
replace that day's copy, and only the newest `BACKUP_KEEP` (default 14) are
kept; other files in the directory are left alone. The copy is consistent even
while the web server writes. A failed backup is logged and makes the run exit 1,
but does not stop the sync.

`BACKUP_DIR` is unset by default, so backups are off unless asked for;
`run_daily_sync.sh` sets it to `backup/`. Oura can resend everything except
the advice history, which is what the backups are for.

#### Off-site copy to Google Drive (encrypted)

Only the advice history (`advice_history` and `advice_followups`) is sent off
the machine, because Oura can resend everything else. When `OFFSITE_REMOTE` is
set, `run_daily_sync.sh` takes the newest `backup/oura-*.db`, writes a copy of it
with every other table dropped to `offsite/advice-YYYY-MM-DD.db`, and uploads
that with [rclone](https://rclone.org/). Unset, nothing is uploaded. Use a
`crypt` remote on top of a Google Drive remote so file names and contents are
encrypted before they leave the machine. One-time setup:

```bash
sudo apt install rclone
rclone config    # 1) new remote "gdrive": type drive, scope drive.file
                 # 2) new remote "gdrive-crypt": type crypt,
                 #    remote = gdrive:oura-backup, encrypt file names too
```

On a headless Pi, the Drive OAuth step needs `rclone authorize "drive"` run on
a machine with a browser. Then pass the remote to the script in the crontab
(`crontab -e`). Cron does not inherit your shell's environment, so a plain
`export` in a terminal has no effect:

```
0 9,11,17,23 * * * OFFSITE_REMOTE=gdrive-crypt: /home/if/work/oura-dashboard-hs/run_daily_sync.sh
```

Check the result in `log/oura-daily-sync.stdio.log` (lines starting with
`offsite:`). Advice saved by `run_advice.sh` reaches Drive on the next sync run.
Each export holds the whole advice history, and nothing is ever deleted from
Drive, so every past analysis is kept (about 0.4 MB a day; delete old files by
hand if that ever matters). Local copies in `offsite/` older than 14 days are
removed; `backup/` is never touched by the upload. **Keep
the crypt password and salt (`rclone config show`) somewhere other than this
machine**: without them the uploaded copies cannot be decrypted.

To restore from Drive when the whole disk is lost, fetch the newest copy with
`rclone copy gdrive-crypt: ./offsite`, start the app once so it creates an empty
database, stop it, and merge the advice in:

```bash
python3 -I -c 'import sqlite3; c = sqlite3.connect("oura.db"); \
  c.execute("ATTACH ? AS a", ("offsite/advice-YYYY-MM-DD.db",)); \
  [c.execute(f"INSERT INTO {t} SELECT * FROM a.{t}") for t in ("advice_history", "advice_followups")]; \
  c.commit()'
```

Then press Sync to fetch the rest from Oura. For a restore from a local full
copy, use the steps below.

To restore, from the project directory, outside the cron sync and advice
times:

```bash
sudo systemctl stop oura-dashboard
mkdir -p restore-aside                       # keep the old files until verified
mv oura.db oura.db-wal oura.db-shm restore-aside/ 2>/dev/null
cp backup/oura-YYYY-MM-DD.db oura.db
python3 -c 'import sqlite3; c = sqlite3.connect("oura.db"); \
  print(c.execute("pragma integrity_check").fetchone()[0], \
        c.execute("select count(*) from advice_history").fetchone()[0], "advices")'
sudo systemctl start oura-dashboard
```

The `-wal` and `-shm` files must not stay beside the restored copy: they belong
to the old database. Log in, check the Advice History calendar, press Sync to
fetch what came after the backup, then delete `restore-aside/`. Advice saved
after the backup was taken is lost.

## Scheduled Advice

The `oura-advice` executable generates advice over the last 14 days, the same
window as the Advice button, and saves it to the history. It exits 1 when
there is no data or the `claude` CLI fails:

```bash
stack exec oura-advice
```

Wire it into cron via `run_advice.sh`, after the morning sync so the last
night is included. For Monday, Wednesday and Friday:

```
0 11,17,23 * * * /home/YOUR_USER/work/oura-dashboard-hs/run_daily_sync.sh
30 11 * * 1,3,5  /home/YOUR_USER/work/oura-dashboard-hs/run_advice.sh
```

A failed run only leaves a log line, so the dashboard warns under the header
when the latest advice is more than 4 days old (`ADVICE_STALE_DAYS` in
`static/helpers.js`, sized for this schedule's weekend gap). With no advice
saved at all it stays quiet.

Scheduled reports are written in `ADVICE_LANGUAGE` (`ja`, the default, or
`en`), set in `.env` or the environment. The same setting is the fallback for
a web request that names no language.

## Adding a language

Advice reports and the advice UI (confirm dialog, report modal, history
calendar) come in Japanese and English; the rest of the dashboard is English
only. To add another language, follow the steps below (French, `fr`, is used
as the example):

1. **`src/Language.hs`** — add a constructor and its ISO 639-1 code:

   ```haskell
   data Language = Ja | En | Fr
   ...
   languageCode Fr = "fr"
   ```

   `allLanguages` and `parseLanguage` derive from `Enum`/`Bounded`, so from
   here on `ADVICE_LANGUAGE=fr` and `{"lang": "fr"}` on `POST /api/advice` are
   accepted (a region subtag such as `fr-CA` is ignored).

2. **`src/Advice.hs`** — add an `adviceStrings Fr` entry. The prompt itself
   is English for every language and needs no translation; only these fields
   vary:
   - `languageName` — the language's name **in English** (`"French"`), as the
     prompt says "Write the entire report in French".
   - `headingStatus`, `headingChanges`, `headingWatch`, `headingAdvice` — the
     report's section headings, written in the new language. Keep the leading
     emoji, which the other languages share.
   - `nothingNotable` — what the "points to watch" section says when there is
     nothing to point out, in the new language.

   `stack build` warns about a non-exhaustive pattern in any per-language
   function the new constructor is missing from (`-Wall`), so a clean build
   means nothing was left out on the server side.

3. **`static/i18n.js`** — the advice UI:
   - Add `"fr"` to `LANGS`. The header toggle cycles through `LANGS` in order.
   - Add a `fr: { ... }` block to `MESSAGES` with every key of the `en` block.
     A missing key falls back to English, so a partial translation works but
     shows mixed text. Keep `{start}`, `{message}` and the other placeholders
     as they are.
   - `lang.button` is the toggle's label (`"FR"`) and `lang.title` its
     tooltip, which names the language the next click switches to. With a
     third language the order becomes ja → en → fr → ja, so update the `ja`
     and `en` tooltips as well.
   - `browserLang()` only recognises Japanese; extend it so a browser set to
     the new language starts in it before the viewer picks one.
   - Month and weekday names in the history calendar and the saved-at times
     come from `Intl` with the language code, so they need no translation.

4. **Tests** — `test/LanguageSpec.hs` uses `fr` as its example of an
   unsupported code; switch it to a code you did not add. Tests that loop over
   `allLanguages` cover the new language automatically. Run `stack test`.

5. **Docs** — mention the new code in `config/settings.yml`'s
   `advice-language` comment and in this README (Features and Scheduled
   Advice), and in `README_ja.md` likewise.

To check it, build, restart the server, switch the toggle to the new language,
and run Advice: the dialog, the loading text and the report should all be in
it. Advice already saved stays in the language it was written in; a new report
following on from one in another language is still written in the new one.

## Logging

Set `LOG_FILE` to write logs to a file; leave it unset to log to stdout (the
default, and what you want during development):

```bash
LOG_FILE=$PWD/log/oura-dashboard.log stack exec oura-dashboard-hs
```

`run_oura_dashboard.sh`, `run_daily_sync.sh` and `run_advice.sh` set this for
you, to `log/oura-dashboard.log`, `log/oura-daily-sync.log` and
`log/oura-advice.log` respectively. The two
processes must not share a file, since each holds its own buffered handle.
Startup crashes that the app cannot log itself land in the matching
`*.stdio.log`. If the log file cannot be opened, the app warns on stderr and
falls back to stdout rather than refusing to start.

Info and above are logged; Debug needs `YESOD_SHOULD_LOG_ALL=true`. Every line
starts with a local-time timestamp:

```
2026-07-20 00:59:30 [Info] sync start: through 2026-07-20, ...
2026-07-20 00:59:31 [Warn] GET /v2/usercollection/daily_sleep returned HTTP 401
```

Request lines keep wai-logger's Apache format, which carries its own timestamp.
Because that format differs from the one above, set `ACCESS_LOG_FILE` to send
request lines to their own file instead of interleaving the two:

```
127.0.0.1 - - [20/Jul/2026:17:24:00 +0900] "GET / HTTP/1.1" 200 - "" "curl/8.21.0"
```

`run_oura_dashboard.sh` sets this to `log/oura-dashboard.access.log`. Leaving
`ACCESS_LOG_FILE` unset merges request lines back into `LOG_FILE`, as before.

### Rotation

Rotation is left to `logrotate` — fast-logger's rotating logger type is not
usable here, because Yesod's logger and the WAI request logger both require a
`LoggerSet`. Create `/etc/logrotate.d/oura-dashboard`:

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

`copytruncate` is required: the app holds the file open, so logrotate must
truncate in place instead of renaming. Verify with:

```bash
sudo logrotate -d /etc/logrotate.d/oura-dashboard   # dry run
sudo logrotate -f /etc/logrotate.d/oura-dashboard   # force a rotation
```

## Tests

```bash
stack test
node --test test/js/*.test.mjs   # the frontend's pure calculations
```

## Project layout

```
config/models.persistentmodels   Persistent models: the existing oura.db schema, plus sleep_periods and oura_events
config/routes.yesodroutes         Route definitions
config/settings.yml               Settings (secrets sourced from .env)
src/Db.hs                         SQLite query/upsert layer
src/Oura.hs                       Oura Ring API v2 client (record of fetch functions)
src/Sync.hs                       Incremental sync logic
src/Advice.hs                     Advice job state + claude CLI worker
src/Language.hs                   Languages an advice report can be written in
src/DailySync.hs                  Daily sync CLI (cron)
src/Backup.hs                     Daily database backup (VACUUM INTO, pruning)
src/ScheduledAdvice.hs            Scheduled advice CLI (cron)
src/Logging.hs                    Log destination setup (LOG_FILE, stdout fallback)
src/Foundation.hs                 App foundation, per-route auth, CSRF, session cookie
src/LoginThrottle.hs              Per-IP brute-force protection for the login form
src/Handler/Auth.hs               Login page (/login) and logout
src/Handler/Api.hs                metrics/heartrate/sleep_periods/events/sync handlers
src/Handler/Advice.hs             Advice endpoints
src/Handler/Home.hs               Serves static/index.html
app/main.hs                       Web server entry point
static/                           Frontend (index.html, *.js, style.css; i18n.js holds the advice UI's ja/en texts)
```

## License

MIT License. See [LICENSE](LICENSE).
