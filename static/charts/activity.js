import { formatDuration } from "../helpers.js";
import { NARROW, makeChart, TIME_SCALE, SERIES_ORANGE, rangeDays, dayWithWeekday, WEEKDAYS } from "./common.js";
import { averageDataset, averageLegend } from "./baseline.js";
import { BINS_PER_DAY, NON_WEAR_NOTE_SECONDS, rhythmBins, binClock, longNonWear } from "./rhythm.js";
import { alignByDay, compareDataset, comparedLabel } from "./compare.js";

// Oura reports the activity times in seconds. Intensity runs low -> high as
// the orange deepens, bottom to top of each bar.
const ACTIVITY_INTENSITIES = [
  { key: "low_activity_time", label: "Low", color: SERIES_ORANGE + "55" },
  { key: "medium_activity_time", label: "Medium", color: SERIES_ORANGE + "aa" },
  { key: "high_activity_time", label: "High", color: SERIES_ORANGE },
];
const SEDENTARY_COLOR = "#9ca3af";
const ALERT_COLOR = "#ef4444";
const sedentaryHours = (r) => (r.sedentary_time == null ? null : r.sedentary_time / 3600);

// Minutes at each intensity stacked as bars, with the sedentary time as a line
// on an hours axis of its own (it runs ~10h against ~3h of activity) and the
// days Oura sent inactivity alerts marked on that line.
export function renderActivityBreakdown(activity, history, state) {
  const byDay = new Map(activity.map((r) => [r.day, r]));

  makeChart("chart-activity-breakdown", state.charts, {
    type: "bar",
    data: {
      datasets: [
        ...ACTIVITY_INTENSITIES.map(({ key, label, color }) => ({
          label,
          data: activity.map((r) => ({ x: r.day, y: r[key] == null ? null : r[key] / 60 })),
          backgroundColor: color,
          borderColor: SERIES_ORANGE,
          borderWidth: 1,
          yAxisID: "yActive",
          stack: "active",
          order: 2,
        })),
        {
          type: "line",
          label: "Sedentary",
          data: activity.map((r) => ({ x: r.day, y: sedentaryHours(r) })),
          yAxisID: "ySedentary",
          borderColor: SEDENTARY_COLOR,
          backgroundColor: SEDENTARY_COLOR + "22",
          pointRadius: 3,
          tension: 0.3,
          spanGaps: true,
          fill: false,
          order: 1,
        },
        {
          type: "line",
          label: "Inactivity alerts",
          // One entry per day, null where there was no alert: the "index"
          // tooltip lines the datasets up by index, and this one wins ties.
          data: activity.map((r) => ({
            x: r.day,
            y: (r.inactivity_alerts ?? 0) > 0 ? sedentaryHours(r) : null,
          })),
          yAxisID: "ySedentary",
          showLine: false,
          pointStyle: "triangle",
          pointRadius: 6,
          pointHoverRadius: 7,
          borderColor: ALERT_COLOR,
          backgroundColor: ALERT_COLOR,
          order: 0,
        },
        averageDataset("Sedentary", history, sedentaryHours, SEDENTARY_COLOR, state.rangeStart, 3,
                       { yAxisID: "ySedentary", order: 1 }),
      ],
    },
    options: {
      responsive: true,
      interaction: { mode: "index", intersect: false },
      scales: {
        x: { ...TIME_SCALE, stacked: true },
        yActive: {
          position: "left",
          stacked: true,
          beginAtZero: true,
          grid: { color: "#2a2d3a" },
          title: { display: !NARROW, text: "active (min)" },
        },
        ySedentary: {
          position: "right",
          beginAtZero: true,
          grid: { drawOnChartArea: false },
          title: { display: !NARROW, text: "sedentary (h)" },
        },
      },
      plugins: {
        legend: averageLegend(),
        tooltip: {
          // The alert marker repeats the sedentary value; the footer names it.
          filter: (item) => item.dataset.label !== "Inactivity alerts",
          callbacks: {
            label: (ctx) => {
              const y = ctx.parsed.y;
              const seconds = y == null ? null : y * (ctx.dataset.yAxisID === "yActive" ? 60 : 3600);
              return `${ctx.dataset.label}: ${formatDuration(seconds)}`;
            },
            footer: (items) => {
              const r = byDay.get(items[0]?.raw?.x);
              if (!r) return "";
              const lines = [];
              if (r.active_calories != null) lines.push(`Active calories: ${r.active_calories} kcal`);
              if (r.inactivity_alerts != null) lines.push(`Inactivity alerts: ${r.inactivity_alerts}`);
              return lines;
            },
          },
        },
      },
    },
  });
}

export function renderSteps(activity, history, state) {
  const { comparison } = state;
  const days = comparison && rangeDays(state.rangeStart, state.rangeEnd);
  const rows = comparison ? alignByDay(activity, days) : activity;
  const steps = (r) => r.steps;
  makeChart("chart-steps", state.charts, {
    type: "bar",
    data: {
      datasets: [
        {
          label: "Steps",
          data: rows.map((r) => ({ x: r.day, y: r.steps ?? null })),
          backgroundColor: "#f59e0b88",
          borderColor: "#f59e0b",
          borderWidth: 1,
          order: 2,
        },
        {
          label: "Goal (8,000)",
          data: rows.map((r) => ({ x: r.day, y: 8000 })),
          type: "line",
          borderColor: "#6b728088",
          borderDash: [4, 4],
          borderWidth: 1.5,
          pointRadius: 0,
          backgroundColor: "transparent",
          order: 1,
        },
        comparison
          ? compareDataset("Steps", comparison.metrics.activity ?? [], steps, "#e2e4ed", comparison, days, 0,
                           { order: 0 })
          : averageDataset("Steps", history, steps, "#fcd34d", state.rangeStart, 0, { order: 0 }),
      ],
    },
    options: {
      responsive: true,
      interaction: { mode: "index", intersect: false },
      scales: {
        x: TIME_SCALE,
        y: {
          beginAtZero: true,
          grid: { color: "#2a2d3a" },
          ticks: { callback: (v) => v >= 1000 ? `${v / 1000}k` : v },
        },
      },
      plugins: {
        legend: { display: false },
        tooltip: {
          callbacks: {
            label: (ctx) =>
              ctx.datasetIndex === 1
                ? "Goal: 8,000"
                : `${comparedLabel(ctx)}: ${ctx.parsed.y == null ? "—" : Math.round(ctx.parsed.y).toLocaleString()}`,
          },
        },
      },
    },
  });
}

// --- Daily rhythm ---

// Brightness rises with activity (against each other and the card, ΔE 16 or
// more; scripts/cvd-check.mjs), and non-wear is hatched as well.
const RHYTHM_LEVELS = {
  rest: { label: "rest", background: "#33406b" },
  sedentary: { label: "sedentary", background: "#6b7280" },
  light: { label: "light", background: SERIES_ORANGE + "aa" },
  hard: { label: "medium / high", background: "#ffc58a" },
  nonwear: { label: "not worn", background: "repeating-linear-gradient(45deg, #9ca3af55 0 2px, transparent 2px 4px)" },
};

const hoursText = (seconds) => `${(seconds / 3600).toFixed(1)} h`;

// Rows are days (newest at the bottom), columns the half hours from 04:00,
// laid out like the contributor heatmaps. Pointing at or tapping a cell names
// it below the grid.
export function renderActivityRhythm(activity, state) {
  const box = document.getElementById("activity-rhythm");
  const detail = document.getElementById("activity-rhythm-detail");
  const note = document.getElementById("activity-rhythm-note");
  if (!box || !state.rangeStart || !state.rangeEnd) return;
  const days = rangeDays(state.rangeStart, state.rangeEnd);
  const byDay = new Map(activity.map((r) => [r.day, r]));
  // Long ranges get thin rows, labelled on Mondays only.
  const dense = days.length > 31;

  const grid = document.createElement("div");
  grid.className = "heatmap-grid rhythm-grid";
  grid.style.gridTemplateColumns = `var(--heatmap-label-width) repeat(${BINS_PER_DAY}, minmax(0, 1fr))`;
  grid.style.gridAutoRows = dense ? (days.length > 90 ? "4px" : "7px") : "14px";
  grid.style.rowGap = dense ? "0" : "2px";

  for (const day of days) {
    const record = byDay.get(day);
    const off = longNonWear(record);
    const label = document.createElement("div");
    label.className = "heatmap-label rhythm-label";
    const weekday = new Date(`${day}T00:00:00Z`).getUTCDay();
    const monday = weekday === 1;
    label.textContent = dense && !monday ? "" : `${off ? "⚠ " : ""}${day.slice(5)} ${WEEKDAYS[weekday]}.`;
    grid.append(label);
    rhythmBins(record).forEach((level, bin) => {
      const cell = document.createElement("div");
      cell.className = "heatmap-cell";
      const what = level ? RHYTHM_LEVELS[level].label : "no data";
      const worn = off ? ` · ⚠ not worn ${hoursText(record.non_wear_time)}` : "";
      cell.dataset.text = `${dayWithWeekday(day)} ${binClock(bin)} · ${what}${worn}`;
      if (level) cell.style.background = RHYTHM_LEVELS[level].background;
      grid.append(cell);
    });
  }

  const axis = document.createElement("div");
  axis.className = "heatmap-axis";
  axis.style.gridColumn = "2 / -1";
  axis.append(...[0, 12, 24, 36, BINS_PER_DAY].map((bin) =>
    Object.assign(document.createElement("span"), { textContent: binClock(bin) })));
  grid.append(document.createElement("div"), axis);

  let selected = null;
  const select = (e) => {
    const cell = e.target.closest(".heatmap-cell");
    if (!cell || cell === selected) return;
    selected?.classList.remove("selected");
    cell.classList.add("selected");
    selected = cell;
    detail.textContent = cell.dataset.text;
  };
  grid.addEventListener("pointerover", select);
  grid.addEventListener("click", select);

  box.replaceChildren(grid);
  detail.textContent = "Tap a cell for its time";

  const offDays = activity.filter((r) => r.day >= state.rangeStart && longNonWear(r));
  note.textContent = offDays.length
    ? `⚠ not worn for ${NON_WEAR_NOTE_SECONDS / 3600} h or more, so a low activity score may only mean that: ${offDays.map((r) => r.day.slice(5)).join(", ")}`
    : "";

  const legend = box.parentElement.querySelector(".heatmap-legend");
  if (legend && !legend.hasChildNodes()) {
    legend.append(...Object.values(RHYTHM_LEVELS).map(({ label, background }) => {
      const item = Object.assign(document.createElement("span"), { className: "day-summary-key" });
      const swatch = Object.assign(document.createElement("span"), { className: "heatmap-swatch" });
      swatch.style.background = background;
      item.append(swatch, label);
      return item;
    }));
  }
}
