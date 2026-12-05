import { test } from "node:test";
import assert from "node:assert/strict";
import { adviceFreshness, parseSavedAt, ADVICE_STALE_DAYS } from "../../static/helpers.js";

const NOW = new Date("2024-01-20T12:00:00Z");

test("parseSavedAt reads the microsecond stamps the server writes", () => {
  assert.equal(parseSavedAt("2024-01-14T05:05:00.123456+00:00").toISOString(), "2024-01-14T05:05:00.123Z");
  assert.ok(isNaN(parseSavedAt("not a time")));
});

test("no advice at all is not a warning", () => {
  assert.equal(adviceFreshness([], NOW), null);
  assert.equal(adviceFreshness(undefined, NOW), null);
});

test("judges the latest advice, whatever the order", () => {
  const history = [
    { day: "2024-01-19", saved_at: "2024-01-19T02:30:00.000000+00:00" },
    { day: "2024-01-10", saved_at: "2024-01-10T02:30:00.000000+00:00" },
  ];
  assert.deepEqual(adviceFreshness(history, NOW), { days: 1, stale: false });
});

test("the weekend gap of the Mon/Wed/Fri schedule is not stale", () => {
  const history = [{ saved_at: "2024-01-17T12:00:00+00:00" }];
  assert.deepEqual(adviceFreshness(history, NOW), { days: 3, stale: false });
});

test("past ADVICE_STALE_DAYS a run has been missed", () => {
  assert.equal(ADVICE_STALE_DAYS, 4);
  const justIn = [{ saved_at: "2024-01-16T12:00:00+00:00" }];
  assert.deepEqual(adviceFreshness(justIn, NOW), { days: 4, stale: false });
  const missed = [{ saved_at: "2024-01-15T06:00:00+00:00" }];
  assert.deepEqual(adviceFreshness(missed, NOW), { days: 5, stale: true });
});
