import { formatDuration } from "../helpers.js";
import { NARROW, makeChart, TIME_SCALE, SERIES_AQUA, dayTints, renderTintKey } from "./common.js";
import { averageDataset, averageLegend } from "./baseline.js";

// Oura reports stress_high and recovery_high in seconds (in 15-minute steps);
// the dashboard shows minutes. The stored stress score is the stress_high value.
export const stressMinutes = (r) => {
  const seconds = r.stress_high ?? r.score;
  return seconds == null ? null : seconds / 60;
};
const recoveryMinutes = (r) => (r.recovery_high == null ? null : r.recovery_high / 60);

const STRESS_COLOR = "#ef4444";
// Tints behind the bars for Oura's day_summary; "normal" days stay plain.
// The --bad orange and --good blue rather than red / green: on the card
// surface every pair keeps ΔE >= 14.6 under protan and deutan simulation
// (scripts/cvd-check.mjs; the red / aqua pair it replaces fell to 4.7 for
// deutan).
const DAY_SUMMARY_TINTS = {
  stressful: { color: "#e8743b33", label: "stressful" },
  restored: { color: "#5598e733", label: "restored" },
};

// High-stress minutes above the axis and high-recovery minutes below it, on a
// background that marks the days Oura summarised as stressful or restored.
export function renderStressRecovery(stress, history, state) {
  const start = state.rangeStart;
  const negated = (value) => (r) => {
    const v = value(r);
    return v == null ? null : -v;
  };
  const summaries = new Map(stress.map((r) => [Date.parse(r.day), r.day_summary]));
  const minutesLabel = (v) => (v == null ? "—" : formatDuration(Math.abs(v) * 60));
  renderTintKey("stress-day-note", Object.values(DAY_SUMMARY_TINTS));

  makeChart("chart-stress", state.charts, {
    type: "bar",
    data: {
      datasets: [
        {
          label: "High stress",
          data: stress.map((r) => ({ x: r.day, y: stressMinutes(r) })),
          backgroundColor: STRESS_COLOR + "88",
          borderColor: STRESS_COLOR,
          borderWidth: 1,
        },
        {
          label: "High recovery",
          data: stress.map((r) => ({ x: r.day, y: negated(recoveryMinutes)(r) })),
          backgroundColor: SERIES_AQUA + "88",
          borderColor: SERIES_AQUA,
          borderWidth: 1,
        },
        // Each average gets a stack of its own so the y stacking that puts
        // the two bars in one column does not add the lines together.
        averageDataset("High stress", history, stressMinutes, "#fca5a5", start, 0, { stack: "stress-avg" }),
        averageDataset("High recovery", history, negated(recoveryMinutes), "#6ee7b7", start, 1, { stack: "recovery-avg" }),
      ],
    },
    options: {
      responsive: true,
      interaction: { mode: "index", intersect: false },
      scales: {
        x: { ...TIME_SCALE, stacked: true },
        y: {
          stacked: true,
          grid: { color: (ctx) => (ctx.tick.value === 0 ? "#6b7280" : "#2a2d3a") },
          title: { display: !NARROW, text: "min (recovery below 0)" },
          ticks: { callback: (v) => Math.abs(v) },
        },
      },
      plugins: {
        legend: averageLegend(),
        tooltip: {
          callbacks: {
            label: (ctx) => `${ctx.dataset.label}: ${minutesLabel(ctx.parsed.y)}`,
            footer: (items) => {
              const summary = summaries.get(items[0]?.parsed?.x);
              return summary ? `Day: ${summary}` : "";
            },
          },
        },
      },
    },
    plugins: [dayTints(new Map([...summaries].flatMap(([ms, summary]) =>
      DAY_SUMMARY_TINTS[summary] ? [[ms, DAY_SUMMARY_TINTS[summary].color]] : [])))],
  });
}
