// The same cases as test/MainSleepSpec.hs, so the charts and the advice (and
// the monthly means) pick the same period as the night's sleep.
import { test } from "node:test";
import assert from "node:assert/strict";
import { mainPeriod } from "../../static/helpers.js";

const p = (id, type, time_in_bed) => ({ id, type, time_in_bed });
const main = (...periods) => mainPeriod(periods)?.id;

test("the long sleep wins over a longer period of another type", () => {
  assert.equal(main(p("nap", "sleep", 30000), p("long", "long_sleep", 20000)), "long");
});

test("the first long sleep wins over a longer second one", () => {
  assert.equal(main(p("a", "long_sleep", 10000), p("b", "long_sleep", 20000)), "a");
});

test("without a long sleep the longest period by time in bed wins", () => {
  assert.equal(main(p("short", "sleep", 3000), p("longer", "sleep", 9000)), "longer");
});

test("the first of equally long periods wins", () => {
  assert.equal(main(p("a", "sleep", 5000), p("b", "sleep", 5000)), "a");
});

test("a missing time in bed counts as zero", () => {
  assert.equal(main(p("unknown", "sleep"), p("known", "sleep", 60)), "known");
});

test("a late nap is never the main period", () => {
  assert.equal(main(p("late", "late_nap", 30000), p("sleep", "sleep", 3000)), "sleep");
  assert.equal(main(p("late", "late_nap", 30000)), undefined);
  assert.equal(main(), undefined);
});
