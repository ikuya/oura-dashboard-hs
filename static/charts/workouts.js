import { makeChart, TIME_SCALE, SERIES_BLUE, SERIES_ORANGE, SERIES_AQUA, valuesByDay,
         dayWithWeekday } from "./common.js";
import { activityLabel } from "./events.js";
import { nightlyVitalsRows } from "./vitals.js";
import { WORKOUT_TYPES, WEEKLY_MEASURES, MAX_STREAK, workoutType, weeklyTotals,
         recoveryByStreak } from "./workoutstats.js";

// "other" is a neutral grey; against the three series colours the smallest
// separation is ΔE 21.4 (strength vs other, deutan; scripts/cvd-check.mjs).
// The heart rate points carry a shape per type as well.
const TYPE_STYLES = {
  walking: { color: SERIES_BLUE, point: "circle" },
  cycling: { color: SERIES_ORANGE, point: "triangle" },
  strengthTraining: { color: SERIES_AQUA, point: "rect" },
  other: { color: "#9ca3af", point: "rectRot" },
};

const typeLabel = (type) => (type === "other" ? "Other" : activityLabel({ activity: type }));

const round = (v, unit) => (unit === "km" ? v.toFixed(1) : Math.round(v).toLocaleString());

// Stacked bars per week (Monday to Sunday), in whichever measure is picked.
export function renderWorkoutWeeks(workouts, state) {
  const measure = WEEKLY_MEASURES.find((m) => m.key === state.workoutMeasure) ?? WEEKLY_MEASURES[0];
  const weeks = weeklyTotals(workouts, measure.value, state.rangeStart, state.rangeEnd);
  // The types are picked by count, so a measure nothing reported (distance,
  // mostly) still draws the weeks, at zero.
  const counts = weeklyTotals(workouts, WEEKLY_MEASURES[0].value, state.rangeStart, state.rangeEnd);
  const types = WORKOUT_TYPES.filter((t) => counts.some((w) => w.totals[t] > 0));
  const note = document.getElementById("workout-weeks-note");
  if (note) {
    note.textContent = types.length && !weeks.some((w) => types.some((t) => w.totals[t] > 0))
      ? `no ${measure.label.toLowerCase()} recorded in this range` : "";
  }

  makeChart("chart-workout-weeks", state.charts, {
    type: "bar",
    data: {
      datasets: types.map((type) => ({
        label: typeLabel(type),
        data: weeks.map((w) => ({ x: w.week, y: w.totals[type] })),
        backgroundColor: TYPE_STYLES[type].color,
      })),
    },
    options: {
      responsive: true,
      interaction: { mode: "index", intersect: false },
      scales: {
        x: { ...TIME_SCALE, time: { ...TIME_SCALE.time, unit: "week" }, stacked: true, offset: true },
        y: { stacked: true, beginAtZero: true, grid: { color: "#2a2d3a" },
             title: { display: true, text: measure.unit || "workouts" } },
      },
      plugins: {
        tooltip: {
          callbacks: {
            title: (items) => {
              const w = weeks[items[0]?.dataIndex];
              return w ? `week of ${w.week}${w.partial ? " (so far)" : ""}` : "";
            },
            label: (ctx) => `${ctx.dataset.label}: ${round(ctx.parsed.y, measure.unit)} ${measure.unit}`.trim(),
          },
        },
      },
    },
  });
}

// The buttons above the weekly bars. Only that chart is redrawn, from what is
// already loaded.
export function setupWorkoutMeasures(box, state) {
  box.replaceChildren(...WEEKLY_MEASURES.map(({ key, label }) => {
    const button = Object.assign(document.createElement("button"),
                                 { type: "button", textContent: label, className: "chart-mode-btn" });
    button.classList.toggle("active", key === state.workoutMeasure);
    button.addEventListener("click", () => {
      state.workoutMeasure = key;
      for (const b of box.children) b.classList.toggle("active", b === button);
      if (state.events) renderWorkoutWeeks(state.events.workouts ?? [], state);
    });
    return button;
  }));
}

// One point per workout at its mean heart rate (`heartrates` is
// /api/workout_heartrate), so an activity can be followed against itself.
export function renderWorkoutHeartRate(workouts, heartrates, state) {
  const byId = new Map(heartrates.map((h) => [h.id, h]));
  const measured = workouts.filter((w) => w.day >= state.rangeStart && byId.has(w.id));
  const types = WORKOUT_TYPES.filter((t) => measured.some((w) => workoutType(w) === t));

  makeChart("chart-workout-hr", state.charts, {
    type: "scatter",
    data: {
      datasets: types.map((type) => ({
        label: typeLabel(type),
        data: measured.filter((w) => workoutType(w) === type).map((w) => ({
          x: w.day, y: byId.get(w.id).average_bpm, samples: byId.get(w.id).samples,
        })),
        borderColor: TYPE_STYLES[type].color,
        backgroundColor: TYPE_STYLES[type].color,
        pointStyle: TYPE_STYLES[type].point,
        pointRadius: 4,
      })),
    },
    options: {
      responsive: true,
      scales: {
        x: { ...TIME_SCALE, min: state.rangeStart, max: state.rangeEnd },
        y: { grace: "5%", grid: { color: "#2a2d3a" }, title: { display: true, text: "bpm" } },
      },
      plugins: {
        tooltip: {
          callbacks: {
            title: (items) => (items[0] ? dayWithWeekday(items[0].raw.x) : ""),
            label: (ctx) => `${ctx.dataset.label}: ${Math.round(ctx.raw.y)} bpm (${ctx.raw.samples} samples)`,
          },
        },
      },
    },
  });
}

const OUTCOMES = [
  { name: "hrv", label: "Night HRV", unit: " ms" },
  { name: "lowest", label: "Lowest HR", unit: " bpm" },
  { name: "readiness", label: "Readiness", unit: "" },
];

// With only a morning or two behind it a mean is mostly noise, so it is
// greyed until there are a few (as in the tag effects).
const MIN_MORNINGS = 3;

// The mornings after a rest day and after one, two, or three or more workout
// days running.
export function renderWorkoutRecovery(workouts, source, warningDays, state) {
  const box = document.getElementById("workout-recovery");
  if (!box || !state.rangeStart || !state.rangeEnd) return;
  const vitals = nightlyVitalsRows(source.periods);
  const groups = recoveryByStreak(workouts, {
    hrv: valuesByDay(vitals, (r) => r.hrv),
    lowest: valuesByDay(vitals, (r) => r.lowest),
    readiness: valuesByDay(source.metrics.readiness ?? [], (r) => r.score),
  }, warningDays, state.rangeStart, state.rangeEnd);

  const el = (tag, text, className) =>
    Object.assign(document.createElement(tag), { textContent: text ?? "", className: className ?? "" });
  const table = el("table", null, "effects-table");
  table.createTHead().insertRow().append(
    el("th", "Day before"), el("th", "Mornings"),
    ...OUTCOMES.map((o) => el("th", o.label)), el("th", "Warnings"));
  const body = table.createTBody();
  for (const g of groups) {
    const label = g.streak === 0 ? "Rest day"
      : g.streak === MAX_STREAK ? `${MAX_STREAK}+ days running`
      : g.streak === 1 ? "1 workout day" : `${g.streak} days running`;
    const tr = body.insertRow();
    tr.append(el("td", label), el("td", String(g.days)));
    for (const o of OUTCOMES) {
      const { mean, n } = g.means[o.name];
      const td = el("td", mean == null ? "—" : `${Math.round(mean)}${o.unit}`,
                    n < MIN_MORNINGS ? "effects-diff few" : "");
      td.title = `n=${n}`;
      tr.append(td);
    }
    tr.append(el("td", g.days ? String(g.warnings) : "—"));
  }
  box.replaceChildren(table);
}
