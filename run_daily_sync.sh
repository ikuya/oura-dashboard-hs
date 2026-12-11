#!/bin/bash
# Cron entry point for the daily incremental sync. Runs the built
# oura-daily-sync executable and appends output to a log file.

export PATH=$HOME/.ghcup/bin:$HOME/.local/bin:$PATH

WORK_DIR=$HOME/work/oura-dashboard-hs

cd "$WORK_DIR" || exit 1
mkdir -p "$WORK_DIR/log"

# The app writes its own log here. Rotation is handled by logrotate; see README.
export LOG_FILE="$WORK_DIR/log/oura-daily-sync.log"

# Anything the app cannot log itself (startup crashes, RTS errors) goes to a
# separate file, so the two writers never share one handle.
STDIO_LOG="$WORK_DIR/log/oura-daily-sync.stdio.log"

# Daily VACUUM INTO copies of oura.db, mainly for the advice history.
export BACKUP_DIR="$WORK_DIR/backup"

# Optional off-site copy: an rclone remote (normally a crypt remote layered on
# Google Drive; see README) that receives the advice history. Only the advice
# tables are exported, since Oura can resend everything else. Unset means no
# upload.
OFFSITE_REMOTE="${OFFSITE_REMOTE:-}"

# Prefer the installed binary; fall back to `stack exec` if not installed.
BIN="$(stack path --local-install-root 2>/dev/null)/bin/oura-daily-sync"
if [ -x "$BIN" ]; then
    "$BIN" >> "$STDIO_LOG" 2>&1
else
    stack exec oura-daily-sync >> "$STDIO_LOG" 2>&1
fi
status=$?

# Upload after the sync so today's backup is included. A failure here makes
# the run exit non-zero but never affects the sync itself. Every export holds
# the whole advice history, and nothing is ever deleted from the remote, so no
# past analysis is lost even if a later export turns out to be bad.
if [ -n "$OFFSITE_REMOTE" ]; then
    OFFSITE_DIR="$WORK_DIR/offsite"
    if ! command -v rclone >/dev/null 2>&1; then
        echo "$(date -Is) offsite: OFFSITE_REMOTE is set but rclone is not installed" >> "$STDIO_LOG"
        status=1
    else
        {
            echo "$(date -Is) offsite: exporting advice tables to $OFFSITE_REMOTE"
            python3 -I "$WORK_DIR/scripts/export-advice.py" "$BACKUP_DIR" "$OFFSITE_DIR" \
                && find "$OFFSITE_DIR" -name 'advice-*.db' -mtime +14 -delete \
                && rclone copy "$OFFSITE_DIR" "$OFFSITE_REMOTE" --include 'advice-*.db'
        } >> "$STDIO_LOG" 2>&1 || status=1
    fi
fi

exit "$status"
