// Run with: node --test test/js/*.test.mjs
import { test } from "node:test";
import assert from "node:assert/strict";
import { asleepByDay, sleepDebt, clockSpread } from "../../static/charts/sleepdebt.js";

const H = 3600;
const nights = (start, hours) => new Map(hours.map((h, i) => {
  const d = new Date(`${start}T00:00:00Z`);
  d.setUTCDate(d.getUTCDate() + i);
  return [d.toISOString().slice(0, 10), h == null ? null : h * H];
}).filter(([, v]) => v != null));

test("asleepByDay sums a night and its naps and skips periods without a total", () => {
  const byDay = asleepByDay([
    { day: "2026-12-01", total_sleep_duration: 6 * H },
    { day: "2026-12-01", total_sleep_duration: 0.5 * H },
    { day: "2026-12-02", total_sleep_duration: null },
  ]);
  assert.deepEqual([...byDay], [["2026-12-01", 6.5 * H]]);
});

test("asleepByDay leaves out a day with late naps only, but keeps a short night", () => {
  const byDay = asleepByDay([
    { day: "2026-12-01", type: "late_nap", total_sleep_duration: 0.5 * H },
    { day: "2026-12-02", type: "sleep", total_sleep_duration: 2.5 * H },
    { day: "2026-12-02", type: "late_nap", total_sleep_duration: 0.5 * H },
  ]);
  assert.deepEqual([...byDay], [["2026-12-02", 3 * H]]);
});

test("sleepDebt sums the shortfall only; a long night does not repay", () => {
  // 14 nights: seven at 6.5h (1h short each), seven at 9h.
  const asleep = nights("2026-12-01", [...Array(7).fill(6.5), ...Array(7).fill(9)]);
  assert.equal(sleepDebt(asleep, "2026-12-14", 7.5 * H), 7 * H);
});

test("sleepDebt looks back only 14 days", () => {
  const asleep = nights("2026-12-01", [5, ...Array(14).fill(7.5)]);
  assert.equal(sleepDebt(asleep, "2026-12-14", 7.5 * H), 2.5 * H);
  assert.equal(sleepDebt(asleep, "2026-12-15", 7.5 * H), 0);
});

test("sleepDebt skips missing days and needs half the window", () => {
  const sparse = nights("2026-12-01", [6, null, 6, null, 6, null, 6, null, 6, null, 6, null, 6, null]);
  assert.equal(sleepDebt(sparse, "2026-12-14", 7.5 * H), 7 * 1.5 * H);
  const tooSparse = nights("2026-12-01", [6, null, 6, null, 6, null, 6, null, 6, null, 6, null, null, null]);
  assert.equal(sleepDebt(tooSparse, "2026-12-14", 7.5 * H), null);
});

test("clockSpread is the population SD over the window", () => {
  // Hours since noon: 23:00, 01:00 (next day) -> 11, 13. SD = 1h.
  const byDay = new Map([
    ["2026-12-01", 11], ["2026-12-02", 13], ["2026-12-03", 11], ["2026-12-04", 13],
    ["2026-12-05", 11], ["2026-12-06", 13], ["2026-12-07", 11], ["2026-12-08", 13],
  ]);
  assert.equal(clockSpread(byDay, "2026-12-08", 8), 1);
  assert.equal(clockSpread(byDay, "2026-12-08", 7).toFixed(4), Math.sqrt(48 / 49).toFixed(4));
  assert.equal(clockSpread(new Map([["2026-12-08", 11]]), "2026-12-08", 7), null);
});
