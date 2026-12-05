// --- Sleep debt and timing regularity ---
//
// Pure functions only (no DOM, no Chart.js), so they run under `node --test`
// as they are; test/js/sleepdebt.test.mjs pins them.
//
// The periods are what /api/sleep_periods returns, which already leaves out
// the short rests Oura does not score (sleep_score_delta null), so every
// period counts towards the day's sleep: the night and its scored naps, the
// same total the Sleep Stage Duration chart stacks.

export const SLEEP_DEBT_DAYS = 14;
export const REGULARITY_DAYS = [7, 14];
export const DEFAULT_SLEEP_TARGET_HOURS = 7.5;
export const SLEEP_TARGET_CHOICES = [6, 6.5, 7, 7.5, 8, 8.5, 9];

// A window with fewer nights than this (a ring left off) says too little.
// Half the window, as the baselines do with theirs.
const minNights = (days) => Math.ceil(days / 2);

function addDays(day, n) {
  const d = new Date(`${day}T00:00:00Z`);
  d.setUTCDate(d.getUTCDate() + n);
  return d.toISOString().slice(0, 10);
}

// The values on the `days` days ending at `lastDay`, skipping missing days.
function windowValues(byDay, lastDay, days) {
  const values = [];
  for (let k = 0; k < days; k++) {
    const v = byDay.get(addDays(lastDay, -k));
    if (v != null) values.push(v);
  }
  return values;
}

// Seconds asleep per day, over every period of the day. A day is left out,
// rather than counted as a short night, when its periods carry no
// total_sleep_duration at all, or when it holds late naps only: the night was
// not recorded (the ring was off), so it says nothing about the debt. That is
// the day mainPeriod() finds no main period for, the same rule the Bedtime /
// Wake chart uses. A short night Oura typed "sleep" rather than "long_sleep"
// still counts.
export function asleepByDay(periods) {
  const byDay = new Map();
  const hasNight = new Set();
  for (const p of periods) {
    if (p.type !== "late_nap") hasNight.add(p.day);
    if (p.total_sleep_duration == null) continue;
    byDay.set(p.day, (byDay.get(p.day) ?? 0) + p.total_sleep_duration);
  }
  for (const day of byDay.keys()) if (!hasNight.has(day)) byDay.delete(day);
  return byDay;
}

// The shortfall against `targetSeconds`, summed over the SLEEP_DEBT_DAYS
// ending at `day`. A night over the target does not pay back an earlier one:
// this is the accumulated shortfall, not a running balance. Days without data
// are skipped (they neither add nor repay), and a window with too few nights
// gives null.
export function sleepDebt(asleep, day, targetSeconds, days = SLEEP_DEBT_DAYS) {
  const values = windowValues(asleep, day, days);
  if (values.length < minNights(days)) return null;
  return values.reduce((debt, s) => debt + Math.max(0, targetSeconds - s), 0);
}

// The population standard deviation of the values in the `days` days ending
// at `day`, or null when too few of them have one. Fed with clock times as
// hours since noon (bedtimeWakeRows), so a bedtime either side of midnight
// does not wrap.
export function clockSpread(byDay, day, days) {
  const values = windowValues(byDay, day, days);
  if (values.length < minNights(days)) return null;
  const mean = values.reduce((a, b) => a + b, 0) / values.length;
  return Math.sqrt(values.reduce((sum, v) => sum + (v - mean) ** 2, 0) / values.length);
}
