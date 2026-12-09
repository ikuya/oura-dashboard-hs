import { test } from "node:test";
import assert from "node:assert/strict";
import { parseViewState, formatViewState } from "../../static/viewstate.js";

const plain = { days: 30, customRange: null, sleepDay: null };

test("the default view has no hash", () => {
  assert.equal(formatViewState(plain), "");
  assert.deepEqual(parseViewState(""), plain);
});

test("a view survives the round trip", () => {
  for (const view of [
    { ...plain, days: 90 },
    { ...plain, customRange: { start: "2026-01-01", end: "2026-03-31" }, sleepDay: "2026-02-10" },
  ]) {
    assert.deepEqual(parseViewState(formatViewState(view, "2026-03-31")), view);
  }
});

test("the latest night is not pinned", () => {
  assert.equal(formatViewState({ ...plain, sleepDay: "2026-12-07" }, "2026-12-07"), "");
  assert.equal(formatViewState({ ...plain, sleepDay: "2026-12-06" }, "2026-12-07"), "#night=2026-12-06");
});

test("unusable values fall back to the default", () => {
  for (const hash of ["#days=45", "#start=2026-02-30&end=2026-03-01", "#start=2026-03-02&end=2026-03-01",
                      "#start=2020-01-01&end=2026-01-01", "#night=yesterday", "#%zz"]) {
    assert.deepEqual(parseViewState(hash), plain, hash);
  }
});
