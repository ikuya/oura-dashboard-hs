import { test } from "node:test";
import assert from "node:assert/strict";
import { rhythmBins, binClock, longNonWear, BINS_PER_DAY } from "../../static/charts/rhythm.js";

const record = (codes, timestamp = "2026-12-01T04:00:00.000+09:00") => ({ class_5_min: codes, timestamp });

test("six five-minute codes make a half hour, from 04:00", () => {
  const bins = rhythmBins(record("111111" + "222233" + "000000"));
  assert.equal(bins.length, BINS_PER_DAY);
  assert.deepEqual(bins.slice(0, 4), ["rest", "sedentary", "nonwear", null]);
  assert.equal(binClock(0), "04:00");
  assert.equal(binClock(41), "00:30");
});

test("ten minutes of medium or high activity mark the half hour", () => {
  assert.equal(rhythmBins(record("222245"))[0], "hard");
  assert.equal(rhythmBins(record("222224"))[0], "sedentary");
});

test("a tie goes to the more active level", () => {
  assert.equal(rhythmBins(record("222333"))[0], "light");
});

test("a record starting later fills the later columns", () => {
  const bins = rhythmBins(record("333333", "2026-12-01T05:00:00.000+09:00"));
  assert.deepEqual(bins.slice(0, 3), [null, null, "light"]);
});

test("only hours off the finger call for a note", () => {
  assert.equal(longNonWear({ non_wear_time: 3600 }), false);
  assert.equal(longNonWear({ non_wear_time: 5 * 3600 }), true);
  assert.equal(longNonWear(undefined), false);
});
