// Laying an earlier period over the selected one: the same number of days
// just before it, or the same stretch a year ago. Free of DOM and Chart.js so
// `node --test` can run it.
import { addDaysStr, rangeDays } from "./days.js";

// 52 weeks rather than 365 days, so weekdays line up (steps and sleep follow
// the week more closely than the calendar date).
const YEAR_OFFSET_DAYS = 364;

export const COMPARE_MODES = {
  prev: { short: "prev", offset: (start, end) => rangeDays(start, end).length },
  year: { short: "1y ago", offset: () => YEAR_OFFSET_DAYS },
};

// The period compared with `start`..`end`: `offset` days earlier.
export function compareRange(mode, start, end) {
  const offset = COMPARE_MODES[mode].offset(start, end);
  return { mode, offset, start: addDaysStr(start, -offset), end: addDaysStr(end, -offset) };
}

// One entry per day of `days`, holding the record `offset` days before it (or
// {} when there is none) under that day. `source` is the record's own date.
// Every series of a chart goes through this, so the "index" tooltip lines
// them up by day.
export function alignByDay(records, days, offset = 0) {
  const byDay = new Map(records.map((r) => [r.day, r]));
  return days.map((day) => {
    const source = addDaysStr(day, -offset);
    return { ...byDay.get(source), day, source };
  });
}

// The earlier period as a faint solid line (the trailing averages are dashed
// and are left out while comparing). `averageOf` ties it to the raw dataset,
// so the legend shows and hides the two together.
export function compareDataset(label, records, value, color, comparison, days, averageOf, extra = {}) {
  return {
    type: "line",
    label: `${label} (${COMPARE_MODES[comparison.mode].short})`,
    data: alignByDay(records, days, comparison.offset)
      .map((r) => ({ x: r.day, y: value(r) ?? null, source: r.source })),
    borderColor: color + "77",
    backgroundColor: color + "77",
    borderWidth: 2,
    pointRadius: 0,
    tension: 0.3,
    spanGaps: true,
    fill: false,
    averageOf,
    compared: true,
    ...extra,
  };
}

// A compared point is drawn on the selected period's day, so its tooltip line
// says which day it really is.
export const comparedLabel = (ctx) =>
  ctx.dataset.compared ? `${ctx.dataset.label} ${ctx.raw.source}` : ctx.dataset.label;
