import { test } from "node:test";
import assert from "node:assert/strict";
import { compareRange, alignByDay, compareDataset, comparedLabel } from "../../static/charts/compare.js";

test("the previous period is the same length, ending the day before", () => {
  assert.deepEqual(compareRange("prev", "2026-03-01", "2026-03-07"),
                   { mode: "prev", offset: 7, start: "2026-02-22", end: "2026-02-28" });
});

test("a year ago is 52 weeks back, on the same weekday", () => {
  const r = compareRange("year", "2026-12-01", "2026-12-07");
  assert.equal(r.start, "2025-12-02");
  assert.equal(new Date(`${r.start}T00:00:00Z`).getUTCDay(), new Date("2026-12-01T00:00:00Z").getUTCDay());
});

test("alignByDay keeps one entry per day, moved forward by the offset", () => {
  const records = [{ day: "2026-01-01", score: 70 }, { day: "2026-01-03", score: 90 }];
  assert.deepEqual(alignByDay(records, ["2026-01-08", "2026-01-09", "2026-01-10"], 7), [
    { day: "2026-01-08", score: 70, source: "2026-01-01" },
    { day: "2026-01-09", source: "2026-01-02" },
    { day: "2026-01-10", score: 90, source: "2026-01-03" },
  ]);
});

test("a compared dataset names the real day in its tooltip label", () => {
  const comparison = compareRange("prev", "2026-01-08", "2026-01-08");
  const ds = compareDataset("Sleep", [{ day: "2026-01-07", score: 80 }], (r) => r.score,
                            "#3987e5", comparison, ["2026-01-08"], 0);
  assert.deepEqual(ds.data, [{ x: "2026-01-08", y: 80, source: "2026-01-07" }]);
  assert.equal(comparedLabel({ dataset: ds, raw: ds.data[0] }), "Sleep (prev) 2026-01-07");
  assert.equal(comparedLabel({ dataset: { label: "Sleep" }, raw: {} }), "Sleep");
});
