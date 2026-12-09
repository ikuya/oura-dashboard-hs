import { test } from "node:test";
import assert from "node:assert/strict";
import { baselineMean, averageDataset, BASELINE_DAYS } from "../../static/charts/baseline.js";
import { addDaysStr } from "../../static/charts/days.js";

const DAY = "2026-03-01";
const score = (r) => r.score;
// Records for the `n` days ending `from` days before DAY, valued by `at(k)`.
const before = (n, at, from = 1) =>
  Array.from({ length: n }, (_, i) => ({ day: addDaysStr(DAY, -(from + i)), score: at(from + i) }));

test("the baseline is the mean of the 28 days before, not counting the day", () => {
  const history = [...before(BASELINE_DAYS, (k) => (k <= 14 ? 70 : 90)),
                   { day: DAY, score: 0 }, ...before(1, () => 0, BASELINE_DAYS + 1)];
  assert.equal(baselineMean(history, score, DAY), 80);
});

test("the baseline needs seven days with a value", () => {
  assert.equal(baselineMean(before(6, () => 80), score, DAY), null);
  assert.equal(baselineMean(before(7, () => 80), score, DAY), 80);
  assert.equal(baselineMean([...before(6, () => 80), ...before(1, () => null, 7)], score, DAY), null);
});

test("the 7-day average trails over the days up to each one", () => {
  const history = Array.from({ length: 10 }, (_, i) => ({ day: addDaysStr(DAY, i), score: i + 1 }));
  const { data } = averageDataset("x", history, score, "#000000", addDaysStr(DAY, 7), 0);
  // Days 2..8, 3..9 and 4..10, reaching back past the range's start.
  assert.deepEqual(data.map((p) => p.y), [5, 6, 7]);
  assert.equal(data[0].x, addDaysStr(DAY, 7));
});

test("the 7-day average needs four days with a value", () => {
  const history = [0, 1, 2, 9].map((i) => ({ day: addDaysStr(DAY, i), score: 10 }));
  const { data } = averageDataset("x", history, score, "#000000", DAY, 0);
  // Three values in the first window, and only one within 7 days of the last.
  assert.deepEqual(data.map((p) => p.y), [null, null, null, null]);
  const four = averageDataset("x", [...history, { day: addDaysStr(DAY, 3), score: 30 }]
    .sort((a, b) => a.day.localeCompare(b.day)), score, "#000000", DAY, 0);
  assert.equal(four.data[3].y, 15);
});
