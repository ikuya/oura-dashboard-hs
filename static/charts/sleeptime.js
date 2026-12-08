// Oura's recommended bedtime (/v2/usercollection/sleep_time, the sleep_time
// metric). Free of DOM and Chart.js so `node --test` can run it.

// The window to go to bed in, in the Bedtime / Wake chart's hours since the
// noon before, or null when Oura gave none. The API counts the offsets in
// seconds from the midnight of the record's day, negative before it.
export function recommendedWindow(record) {
  const { start_offset: from, end_offset: to } = record?.optimal_bedtime ?? {};
  return from == null || to == null ? null : { from: 24 + from / 3600, to: 24 + to / 3600 };
}

// How far outside the window `bed` (same scale) fell: "in the window",
// "20 min early" or "1h 5m late".
export function bedtimeAgainstWindow(bed, { from, to }) {
  const minutes = Math.round((bed < from ? bed - from : bed > to ? bed - to : 0) * 60);
  if (minutes === 0) return "in the window";
  const m = Math.abs(minutes);
  const text = m < 60 ? `${m} min` : `${Math.floor(m / 60)}h ${m % 60}m`;
  return `${text} ${minutes < 0 ? "early" : "late"}`;
}

// What the heading says when the range has no window to draw: the latest
// day's advice ("earlier_bedtime" → "earlier bedtime").
export function sleepTimeNote(records) {
  if (records.some(recommendedWindow)) return "band: recommended bedtime";
  const latest = records.findLast((r) => r.recommendation);
  return latest
    ? `no recommended window in this range · Oura (${latest.day}): ${latest.recommendation.replaceAll("_", " ")}`
    : "";
}
