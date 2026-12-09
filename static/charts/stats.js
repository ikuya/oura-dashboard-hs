// The statistics behind the correlation charts. Free of DOM and Chart.js so
// `node --test` can run it.

export const MIN_CORRELATION_POINTS = 7;
export const WEEKDAY_ORDER = [1, 2, 3, 4, 5, 6, 0]; // Monday first, like the calendar
export const isWeekend = (day) => [0, 6].includes(new Date(`${day}T00:00:00Z`).getUTCDay());

const mean = (values) => values.reduce((a, b) => a + b, 0) / values.length;

// Pearson's r and the least-squares line of y on x, or null when there are too
// few points or no spread to fit.
export function linearFit(points) {
  if (points.length < MIN_CORRELATION_POINTS) return null;
  const mx = mean(points.map((p) => p.x));
  const my = mean(points.map((p) => p.y));
  const sxx = points.reduce((a, p) => a + (p.x - mx) ** 2, 0);
  const syy = points.reduce((a, p) => a + (p.y - my) ** 2, 0);
  const sxy = points.reduce((a, p) => a + (p.x - mx) * (p.y - my), 0);
  if (sxx === 0 || syy === 0) return null;
  const slope = sxy / sxx;
  return { r: sxy / Math.sqrt(sxx * syy), slope, intercept: my - slope * mx };
}

// Each weekday's mean per series, as the difference from the series' mean over
// the whole range: on a 0-100 axis a few points' difference would not show.
export function weekdayAverages(records, value) {
  const valued = records.flatMap((r) => {
    const v = value(r);
    return v == null ? [] : [{ dow: new Date(`${r.day}T00:00:00Z`).getUTCDay(), weekend: isWeekend(r.day), v }];
  });
  if (valued.length === 0) return null;
  const overall = mean(valued.map((e) => e.v));
  const meanOf = (es) => (es.length ? mean(es.map((e) => e.v)) : null);
  return {
    overall,
    byWeekday: WEEKDAY_ORDER.map((dow) => {
      const es = valued.filter((e) => e.dow === dow);
      return { avg: meanOf(es), n: es.length };
    }),
    weekday: meanOf(valued.filter((e) => !e.weekend)),
    weekend: meanOf(valued.filter((e) => e.weekend)),
  };
}
