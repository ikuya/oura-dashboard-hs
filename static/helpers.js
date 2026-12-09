export function localDateStr(d = new Date()) {
  return `${d.getFullYear()}-${String(d.getMonth() + 1).padStart(2, "0")}-${String(d.getDate()).padStart(2, "0")}`;
}

export function todayStr() {
  return localDateStr();
}

export function daysAgoStr(n) {
  const d = new Date();
  d.setDate(d.getDate() - n);
  return localDateStr(d);
}

// The UTC offset an ISO timestamp was written with, as a luxon zone such as
// "UTC-05:00", so a time axis can show the clock where it was recorded. "Z" or
// no offset at all is UTC.
export function recordedZone(iso) {
  const m = /([+-]\d{2}:\d{2})$/.exec(iso ?? "");
  return m ? `UTC${m[1]}` : "UTC";
}

// An ISO timestamp's date and clock as written, i.e. where it was recorded,
// rather than converted to the browser's zone: "2024-11-05T23:06:00-05:00"
// gives { month: "11", day: "05", hour: "23", minute: "06" }.
export function recordedClock(iso) {
  const m = /^\d{4}-(\d{2})-(\d{2})T(\d{2}):(\d{2})/.exec(iso ?? "");
  return m ? { month: m[1], day: m[2], hour: m[3], minute: m[4] } : null;
}

export function scoreColor(v) {
  if (v == null) return "#6b7280";
  if (v >= 80) return "#22c55e";
  if (v >= 60) return "#eab308";
  return "#ef4444";
}

// The band scoreColor / scoreClass paint, spelled out so the card does not
// rest on telling green, yellow and red apart.
export function scoreLabel(v) {
  if (v == null) return null;
  if (v >= 80) return "Good";
  if (v >= 60) return "Fair";
  return "Low";
}

export function scoreClass(v) {
  if (v == null) return "score-neutral";
  if (v >= 80) return "score-green";
  if (v >= 60) return "score-yellow";
  return "score-red";
}

export function setStatus(msg, isError = false) {
  const el = document.getElementById("status-bar");
  el.textContent = msg;
  el.className = isError ? "error" : "";
}

// Seconds as "7h 4m" / "34m". Used by the sleep stage tooltips and tabs.
export function formatDuration(seconds) {
  if (seconds == null) return "—";
  const h = Math.floor(seconds / 3600);
  const m = Math.round((seconds % 3600) / 60);
  return h > 0 ? `${h}h ${m}m` : `${m}m`;
}

// The long sleep if the night has one, otherwise its longest period (the first
// of equals). A late nap is never the night's sleep, so a day holding nothing
// else has no main period and this returns undefined. Mirrors mainSleepPeriod
// in src/Db.hs; test/js/mainperiod.test.mjs and test/MainSleepSpec.hs run the
// same cases.
export function mainPeriod(periods) {
  const candidates = periods.filter((p) => p.type !== "late_nap");
  return candidates.find((p) => p.type === "long_sleep")
    ?? candidates.reduce(
         (a, b) => ((b.time_in_bed ?? 0) > (a.time_in_bed ?? 0) ? b : a),
         candidates[0]);
}

// cron syncs at 11:00, 17:00 and 23:00, so the longest normal gap is the 12
// hours overnight. Past STALE_HOURS at least one run has been missed; past
// VERY_STALE_HOURS the data is a day or more behind.
export const STALE_HOURS = 13;
export const VERY_STALE_HOURS = 25;

// Judged on the metric that synced longest ago: a sync that keeps failing for
// one endpoint leaves the others fresh, and that is exactly the case to flag.
// Metrics never synced are left out unless nothing has synced at all.
export function syncFreshness(status, now = new Date()) {
  const synced = Object.entries(status)
    .filter(([, v]) => v.last_synced_at)
    .map(([metric, v]) => ({ metric, at: new Date(v.last_synced_at) }));
  if (synced.length === 0) return { level: "very-stale", oldest: null, lagging: [] };

  const hoursAgo = (at) => (now - at) / 3_600_000;
  const oldest = synced.reduce((a, b) => (b.at < a.at ? b : a));
  const hours = hoursAgo(oldest.at);
  const level = hours > VERY_STALE_HOURS ? "very-stale" : hours > STALE_HOURS ? "stale" : "fresh";
  const lagging = synced.filter((s) => hoursAgo(s.at) > STALE_HOURS).map((s) => s.metric);
  return { level, oldest: oldest.at, hours, lagging };
}

// cron runs oura-advice on Monday, Wednesday and Friday (see README), so the
// longest normal gap is the three days over the weekend. Past
// ADVICE_STALE_DAYS at least one run has been missed.
export const ADVICE_STALE_DAYS = 4;

// A saved_at like 2024-01-14T05:05:00.123456+00:00 as a Date (Invalid Date
// when it is not one). Date can't parse the microseconds, so they are cut to
// milliseconds first.
export function parseSavedAt(savedAt) {
  return new Date(String(savedAt).replace(/(\.\d{3})\d+/, "$1"));
}

// How many whole days ago the latest advice in /api/advice/history was saved,
// and whether that is past ADVICE_STALE_DAYS. null without any advice: the
// scheduled runs may simply not be set up, and there is nothing to warn about.
export function adviceFreshness(history, now = new Date()) {
  const times = (history ?? []).map((e) => parseSavedAt(e.saved_at)).filter((d) => !isNaN(d));
  if (times.length === 0) return null;
  const latest = Math.max(...times);
  const days = (now - latest) / 86_400_000;
  return { days: Math.floor(days), stale: days > ADVICE_STALE_DAYS };
}

export function formatAge(hours) {
  if (hours < 1) return `${Math.max(1, Math.round(hours * 60))}m`;
  if (hours < 48) return `${Math.round(hours)}h`;
  return `${Math.round(hours / 24)}d`;
}
