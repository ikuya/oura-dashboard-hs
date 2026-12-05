// --- Early warning: "different from usual" days ---
//
// The browser's copy of src/EarlyWarning.hs, which builds the same list for
// the advice payload. The constants and the cases in
// test/js/earlywarning.test.mjs and test/EarlyWarningSpec.hs are kept
// identical so the two agree. Pure (no DOM, no Chart.js), so it runs under
// `node --test`.
//
// A day warns when two or more of these signals sit 1.5 SD or more from the
// mean of the 28 days before it, in the unwelcome direction. It is a notice
// that the body reads unlike its usual self, not a medical judgement.

import { addDaysStr } from "./days.js";

// `sign` is +1 where a rise is unwelcome and -1 where a fall is. The order is
// the Haskell Signal type's.
export const WARNING_SIGNALS = [
  { key: "temperature_deviation", label: "Temperature", unit: "°C", digits: 2, sign: 1 },
  { key: "average_hrv", label: "HRV", unit: "ms", digits: 0, sign: -1 },
  { key: "lowest_heart_rate", label: "Lowest HR", unit: "bpm", digits: 0, sign: 1 },
  { key: "average_breath", label: "Breath", unit: "/min", digits: 1, sign: 1 },
];

export const WARNING_BASELINE_DAYS = 28;
const MIN_BASELINE_VALUES = 7;
export const Z_THRESHOLD = 1.5;
const MIN_SIGNALS = 2;

// `series` maps each signal's key to a Map of day -> value, reaching
// WARNING_BASELINE_DAYS before the first of `days`. Returns
// [{ day, deviations: [{ key, value, mean, z }] }] for the days that warn;
// z keeps its sign, so a fallen HRV has a negative z.
export function earlyWarnings(series, days) {
  return days.flatMap((day) => {
    const deviations = WARNING_SIGNALS.flatMap((signal) => {
      const d = deviation(series[signal.key], day, signal.sign);
      return d ? [{ key: signal.key, ...d }] : [];
    });
    return deviations.length >= MIN_SIGNALS ? [{ day, deviations }] : [];
  });
}

function deviation(byDay, day, sign) {
  const value = byDay?.get(day);
  if (value == null) return null;
  const past = [];
  for (let k = 1; k <= WARNING_BASELINE_DAYS; k++) {
    const v = byDay.get(addDaysStr(day, -k));
    if (v != null) past.push(v);
  }
  if (past.length < MIN_BASELINE_VALUES) return null;
  const mean = past.reduce((a, b) => a + b, 0) / past.length;
  const sd = Math.sqrt(past.reduce((sum, v) => sum + (v - mean) ** 2, 0) / past.length);
  if (!(sd > 0)) return null;
  const z = (value - mean) / sd;
  return z * sign >= Z_THRESHOLD ? { value, mean, z } : null;
}
