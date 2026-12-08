// Calendar arithmetic on "YYYY-MM-DD" strings. Kept free of DOM and Chart.js,
// so the pure calculation modules (baseline.js, sleepdebt.js, ...) can import
// it and still run under `node --test`. common.js re-exports it.

export function addDaysStr(day, n) {
  const d = new Date(`${day}T00:00:00Z`);
  d.setUTCDate(d.getUTCDate() + n);
  return d.toISOString().slice(0, 10);
}

// Every day from `start` through `end`, inclusive.
export function rangeDays(start, end) {
  const days = [];
  for (let d = start; d <= end; d = addDaysStr(d, 1)) days.push(d);
  return days;
}

// Day → `value` of that day's record, leaving out the days without one.
export function valuesByDay(records, value) {
  return new Map(records.flatMap((r) => {
    const v = value(r);
    return v == null ? [] : [[r.day, v]];
  }));
}
