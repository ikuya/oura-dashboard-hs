import { test } from "node:test";
import assert from "node:assert/strict";
import { linearFit, weekdayAverages, MIN_CORRELATION_POINTS } from "../../static/charts/stats.js";

const points = (n, f) => Array.from({ length: n }, (_, x) => ({ x, y: f(x) }));
const close = (a, b) => assert.ok(Math.abs(a - b) < 1e-9, `${a} != ${b}`);

test("an exact line has r of ±1 and its own slope and intercept", () => {
  const up = linearFit(points(8, (x) => 2 * x + 3));
  close(up.r, 1);
  close(up.slope, 2);
  close(up.intercept, 3);
  close(linearFit(points(8, (x) => -x)).r, -1);
});

test("scatter around a line is fitted by least squares", () => {
  // y = x with ±1 alternating: sxx 42, sxy 38, syy 42 over x = 0..7.
  const fit = linearFit(points(8, (x) => x + (x % 2 === 0 ? 1 : -1)));
  close(fit.slope, 38 / 42);
  close(fit.r, 38 / Math.sqrt(42 * 42));
});

test("too few points or no spread gives no fit", () => {
  assert.equal(linearFit(points(MIN_CORRELATION_POINTS - 1, (x) => x)), null);
  assert.equal(linearFit(points(8, () => 5)), null);
  assert.equal(linearFit(points(8, (x) => x).map((p) => ({ ...p, x: 1 }))), null);
});

test("weekday means run Monday first, with the weekend apart", () => {
  const stats = weekdayAverages([
    { day: "2026-03-02", v: 70 }, // Monday
    { day: "2026-03-09", v: 80 }, // Monday
    { day: "2026-03-07", v: 90 }, // Saturday
    { day: "2026-03-08", v: null }, // Sunday, no value
  ], (r) => r.v);
  assert.equal(stats.overall, 80);
  assert.deepEqual(stats.byWeekday[0], { avg: 75, n: 2 });
  assert.deepEqual(stats.byWeekday[5], { avg: 90, n: 1 });
  assert.deepEqual(stats.byWeekday[6], { avg: null, n: 0 });
  assert.deepEqual([stats.weekday, stats.weekend], [75, 90]);
  assert.equal(weekdayAverages([], (r) => r.v), null);
});
