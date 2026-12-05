import { test } from "node:test";
import assert from "node:assert/strict";
import { recordedClock, recordedZone } from "../../static/helpers.js";

test("recordedZone names the offset a timestamp was written with", () => {
  assert.equal(recordedZone("2024-11-05T23:06:00-05:00"), "UTC-05:00");
  assert.equal(recordedZone("2024-11-05T23:06:00.000+09:00"), "UTC+09:00");
});

test("recordedZone falls back to UTC", () => {
  assert.equal(recordedZone("2024-11-05T23:06:00Z"), "UTC");
  assert.equal(recordedZone("2024-11-05T23:06:00"), "UTC");
  assert.equal(recordedZone(undefined), "UTC");
});

test("recordedClock keeps the clock where it was recorded", () => {
  // 13:06 the next day in Japan, but 23:06 where it was slept.
  assert.deepEqual(recordedClock("2024-11-05T23:06:30-05:00"),
    { month: "11", day: "05", hour: "23", minute: "06" });
  assert.equal(recordedClock("not a time"), null);
  assert.equal(recordedClock(null), null);
});
