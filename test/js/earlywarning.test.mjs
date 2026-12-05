// The same cases as test/EarlyWarningSpec.hs, so the browser's copy of the
// rule and the advice payload's agree.
import { test } from "node:test";
import assert from "node:assert/strict";
import { earlyWarnings } from "../../static/charts/earlywarning.js";
import { addDaysStr } from "../../static/charts/days.js";

const DAY0 = "2024-01-29";

// The 28 days before DAY0 alternating between a and b, then DAY0 itself.
function series(a, b, today) {
  const m = new Map([[DAY0, today]]);
  for (let k = 1; k <= 28; k++) m.set(addDaysStr(DAY0, -k), k % 2 === 0 ? a : b);
  return m;
}

// HRV 40/60 (mean 50, SD 10), lowest HR 50/54 (mean 52, SD 2),
// temperature -0.1/0.1 (mean 0, SD 0.1), breath 14/15 (mean 14.5, SD 0.5).
const baseline = (hrv, lowest, temp, breath) => ({
  average_hrv: series(40, 60, hrv),
  lowest_heart_rate: series(50, 54, lowest),
  temperature_deviation: series(-0.1, 0.1, temp),
  average_breath: series(14, 15, breath),
});

const signalsOn = (s) => earlyWarnings(s, [DAY0]).map((w) => w.deviations.map((d) => d.key));

test("warns when two signals move the unwelcome way past 1.5 SD", () => {
  assert.deepEqual(signalsOn(baseline(34, 55.2, 0.1, 14.5)), [["average_hrv", "lowest_heart_rate"]]);
  const [w] = earlyWarnings(baseline(34, 55.2, 0.1, 14.5), [DAY0]);
  assert.equal(w.day, DAY0);
  assert.equal(w.deviations[0].mean, 50);
  assert.ok(Math.abs(w.deviations[0].z + 1.6) < 1e-9);
});

test("is silent with only one signal out of range", () => {
  assert.deepEqual(signalsOn(baseline(34, 52, 0, 14.5)), []);
});

test("ignores a move the welcome way, however large", () => {
  assert.deepEqual(signalsOn(baseline(80, 55.2, 0, 14.5)), []);
});

test("counts temperature and breathing rises", () => {
  assert.deepEqual(signalsOn(baseline(50, 52, 0.2, 15.4)), [["temperature_deviation", "average_breath"]]);
});

test("needs seven baseline days", () => {
  const full = baseline(34, 55.2, 0.1, 14.5);
  const sparse = Object.fromEntries(Object.entries(full).map(([k, m]) =>
    [k, new Map([...m].filter(([d]) => d === DAY0 || d > addDaysStr(DAY0, -7)))]));
  assert.deepEqual(signalsOn(sparse), []);
});
