import { test } from "node:test";
import assert from "node:assert/strict";
import { weekStart, weeklyTotals, streakOn, recoveryByStreak, WEEKLY_MEASURES }
  from "../../static/charts/workoutstats.js";

const workout = (day, activity = "walking", minutes = 30) => ({
  day, activity, calories: 100, distance: null,
  start_datetime: `${day}T10:00:00+09:00`,
  end_datetime: new Date(Date.parse(`${day}T10:00:00+09:00`) + minutes * 60000).toISOString(),
});
const minutes = WEEKLY_MEASURES.find((m) => m.key === "minutes").value;

test("weeks start on Monday", () => {
  assert.equal(weekStart("2026-12-07"), "2026-12-07"); // a Monday
  assert.equal(weekStart("2026-12-13"), "2026-12-07"); // the Sunday after
});

test("weekly totals cover whole weeks, split by type, up to the end", () => {
  const weeks = weeklyTotals(
    [workout("2026-11-30"), workout("2026-12-03", "yardwork", 10),
     workout("2026-12-08", "cycling", 45), workout("2026-12-10")],
    minutes, "2026-12-02", "2026-12-09");
  assert.deepEqual(weeks, [
    { week: "2026-11-30", totals: { walking: 30, cycling: 0, strengthTraining: 0, other: 10 }, partial: false },
    { week: "2026-12-07", totals: { walking: 0, cycling: 45, strengthTraining: 0, other: 0 }, partial: true },
  ]);
});

test("a streak counts back over consecutive workout days, capped at three", () => {
  const days = new Set(["2026-01-01", "2026-01-02", "2026-01-03", "2026-01-04", "2026-01-06"]);
  assert.equal(streakOn(days, "2026-01-05"), 0);
  assert.equal(streakOn(days, "2026-01-06"), 1);
  assert.equal(streakOn(days, "2026-01-02"), 2);
  assert.equal(streakOn(days, "2026-01-04"), 3);
});

test("each morning is averaged under the streak of the day before", () => {
  const hrv = new Map([["2026-01-02", 40], ["2026-01-03", 30], ["2026-01-04", 50]]);
  const groups = recoveryByStreak([workout("2026-01-01"), workout("2026-01-02")], { hrv },
                                  ["2026-01-03"], "2026-01-02", "2026-01-04");
  assert.deepEqual(groups.map((g) => [g.streak, g.days, g.warnings, g.means.hrv]), [
    [0, 1, 0, { mean: 50, n: 1 }],
    [1, 1, 0, { mean: 40, n: 1 }],
    [2, 1, 1, { mean: 30, n: 1 }],
    [3, 0, 0, { mean: null, n: 0 }],
  ]);
});
