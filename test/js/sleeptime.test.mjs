import { test } from "node:test";
import assert from "node:assert/strict";
import { recommendedWindow, bedtimeAgainstWindow, sleepTimeNote } from "../../static/charts/sleeptime.js";

const window = { day: "2023-07-20", recommendation: "follow_optimal_bedtime",
                 optimal_bedtime: { day_tz: 32400, start_offset: -4500, end_offset: -900 } };
const none = { day: "2026-12-06", recommendation: "earlier_bedtime", optimal_bedtime: null };

test("offsets are seconds from the day's midnight", () => {
  assert.deepEqual(recommendedWindow(window), { from: 22.75, to: 23.75 });
  assert.equal(recommendedWindow(none), null);
  assert.equal(recommendedWindow(undefined), null);
});

test("a bedtime is placed against the window", () => {
  const w = { from: 22.75, to: 23.75 };
  assert.equal(bedtimeAgainstWindow(23, w), "in the window");
  assert.equal(bedtimeAgainstWindow(22.5, w), "15 min early");
  assert.equal(bedtimeAgainstWindow(24.85, w), "1h 6m late");
});

test("without a window the note carries the latest advice", () => {
  assert.equal(sleepTimeNote([window, none]), "band: recommended bedtime");
  assert.equal(sleepTimeNote([none]),
               "no recommended window in this range · Oura (2026-12-06): earlier bedtime");
  assert.equal(sleepTimeNote([]), "");
});
