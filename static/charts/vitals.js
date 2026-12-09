import { mainPeriod } from "../helpers.js";
import { makeChart, TIME_SCALE, TIME_SCALE_MINUTE, SERIES_BLUE, SERIES_ORANGE, SERIES_AQUA,
         groupByDay, rangeDays, dayBands, dayTints, renderTintKey } from "./common.js";
import { averageDataset, averageLegend } from "./baseline.js";
import { alignByDay, compareDataset, comparedLabel } from "./compare.js";

// --- Nightly vitals ---

const HRV_COLOR = SERIES_BLUE;
const HR_COLOR = SERIES_ORANGE;

// One point per night from the main period alone: a nap's HRV and lowest heart
// rate are not comparable with a night's (and are often missing).
export function nightlyVitalsRows(periods) {
  const byDay = groupByDay(periods);
  return [...byDay.keys()].sort().flatMap((day) => {
    const main = mainPeriod(byDay.get(day));
    return main ? [{
      day,
      hrv: main.average_hrv ?? null,
      lowest: main.lowest_heart_rate ?? null,
      average: main.average_heart_rate ?? null,
      breath: main.average_breath ?? null,
    }] : [];
  });
}

// `warningDays` are shaded: the early-warning days (earlywarning.js).
export function renderNightlyVitals(periods, historyRows, state, warningDays = []) {
  const { comparison } = state;
  const days = comparison && rangeDays(state.rangeStart, state.rangeEnd);
  const nights = nightlyVitalsRows(periods);
  const rows = comparison ? alignByDay(nights, days) : nights;
  const byDay = new Map(rows.map((r) => [r.day, r]));
  const line = (label, field, color, axis, extra = {}) => ({
    label,
    data: rows.map((r) => ({ x: r.day, y: r[field] })),
    yAxisID: axis,
    borderColor: color,
    backgroundColor: color + "22",
    pointRadius: 3,
    tension: 0.3,
    spanGaps: true,
    fill: false,
    ...extra,
  });

  makeChart("chart-nightly-vitals", state.charts, {
    type: "line",
    plugins: [dayBands(warningDays)],
    data: {
      datasets: [
        line("Average HRV", "hrv", HRV_COLOR, "yHrv"),
        line("Lowest HR", "lowest", HR_COLOR, "yHr"),
        line("Average HR", "average", HR_COLOR, "yHr",
             { borderDash: [2, 3], borderWidth: 1, pointRadius: 0 }),
        // Only HRV is compared; the heart rate lines stay the selected period's.
        ...(comparison ? [
          compareDataset("Average HRV", nightlyVitalsRows(comparison.sleepPeriods), (r) => r.hrv,
                         HRV_COLOR, comparison, days, 0, { yAxisID: "yHrv" }),
        ] : [
          averageDataset("Average HRV", historyRows, (r) => r.hrv, HRV_COLOR, state.rangeStart, 0,
                         { yAxisID: "yHrv" }),
          averageDataset("Lowest HR", historyRows, (r) => r.lowest, HR_COLOR, state.rangeStart, 1,
                         { yAxisID: "yHr" }),
        ]),
      ],
    },
    options: {
      responsive: true,
      interaction: { mode: "index", intersect: false },
      scales: {
        x: TIME_SCALE,
        yHrv: { position: "left", grid: { color: "#2a2d3a" }, title: { display: true, text: "HRV (ms)" } },
        yHr: { position: "right", grid: { drawOnChartArea: false }, title: { display: true, text: "HR (bpm)" } },
      },
      plugins: {
        legend: averageLegend(),
        tooltip: {
          callbacks: {
            label: (ctx) => `${comparedLabel(ctx)}: ${ctx.parsed.y == null ? "—" : Math.round(ctx.parsed.y)} ${ctx.dataset.yAxisID === "yHrv" ? "ms" : "bpm"}`,
            // The respiratory rate has a scale of its own (~14/min) and would
            // flatten either axis, so it is reported here rather than drawn.
            footer: (items) => {
              const breath = byDay.get(items[0]?.raw?.x)?.breath;
              return breath == null ? "" : `Breath: ${breath.toFixed(1)} /min`;
            },
          },
        },
      },
    },
  });
}

// --- Other vitals ---

const SPO2_COLOR = "#38bdf8";
const BDI_COLOR = SERIES_ORANGE;

export function spo2Average(r) {
  const v = r.spo2_percentage;
  return (typeof v === "object" && v !== null ? v.average : v) ?? r.score ?? null;
}

// The breathing disturbance index (events per hour of sleep) is drawn as bars
// on an axis of its own, under the SpO2 line it often moves against.
export function renderSpo2(spo2, state) {
  makeChart("chart-spo2", state.charts, {
    type: "bar",
    data: {
      datasets: [
        {
          type: "line",
          label: "SpO2 (%)",
          data: spo2.map((r) => ({ x: r.day, y: spo2Average(r) })),
          yAxisID: "y",
          borderColor: SPO2_COLOR,
          backgroundColor: SPO2_COLOR + "22",
          tension: 0.3,
          spanGaps: true,
          pointRadius: 3,
          order: 0,
        },
        {
          label: "Breathing disturbance index",
          data: spo2.map((r) => ({ x: r.day, y: r.breathing_disturbance_index ?? null })),
          yAxisID: "yBdi",
          backgroundColor: BDI_COLOR + "66",
          borderColor: BDI_COLOR,
          borderWidth: 0,
          order: 1,
        },
      ],
    },
    options: {
      responsive: true,
      interaction: { mode: "index", intersect: false },
      scales: {
        x: TIME_SCALE,
        y: { min: 90, max: 100, grid: { color: "#2a2d3a" }, title: { display: true, text: "SpO2 (%)" } },
        yBdi: {
          position: "right",
          min: 0,
          suggestedMax: 15,
          grid: { drawOnChartArea: false },
          title: { display: true, text: "BDI (/h)" },
        },
      },
      plugins: {
        tooltip: {
          callbacks: {
            label: (ctx) => ctx.parsed.y == null ? `${ctx.dataset.label}: —`
              : ctx.dataset.yAxisID === "yBdi" ? `BDI: ${ctx.parsed.y} /h`
              : `SpO2: ${ctx.parsed.y.toFixed(1)} %`,
          },
        },
      },
    },
  });
}

export function renderTemperature(temperature, state, warningDays = []) {
  makeChart("chart-temp", state.charts, {
    type: "line",
    plugins: [dayBands(warningDays)],
    data: {
      datasets: [{
        label: "Temp deviation (°C)",
        data: temperature.map((r) => ({ x: r.day, y: r.temperature_deviation ?? null })),
        borderColor: "#fb923c",
        backgroundColor: "#fb923c22",
        tension: 0.3,
        spanGaps: true,
        pointRadius: 3,
      }],
    },
    options: {
      responsive: true,
      scales: {
        x: TIME_SCALE,
        y: {
          grid: { color: "#2a2d3a" },
          ticks: { callback: (v) => (v > 0 ? `+${parseFloat(v.toFixed(1))}` : parseFloat(v.toFixed(1))) },
        },
      },
      plugins: {
        legend: { display: false },
        annotation: undefined,
      },
    },
  });
}

export function renderHeartRate(hrData, state) {
  makeChart("chart-hr", state.charts, {
    type: "line",
    data: {
      datasets: [{
        label: "BPM",
        data: hrData.map((r) => ({ x: r.timestamp, y: r.bpm })),
        borderColor: "#f43f5e",
        backgroundColor: "#f43f5e11",
        tension: 0.1,
        pointRadius: 0,
        borderWidth: 1.5,
      }],
    },
    options: {
      responsive: true,
      scales: {
        x: TIME_SCALE_MINUTE,
        y: { grid: { color: "#2a2d3a" } },
      },
      plugins: { legend: { display: false } },
      animation: false,
    },
  });
}

// Oura's three resilience contributors, each a 0-100 score smoothed over
// about two weeks. All three go to the CSV export; the chart shows two.
export const RESILIENCE_CONTRIBUTORS = [
  { key: "sleep_recovery", label: "Sleep recovery", color: SERIES_BLUE },
  { key: "daytime_recovery", label: "Daytime recovery", color: SERIES_AQUA },
  { key: "stress", label: "Stress", color: SERIES_ORANGE },
];

// Background tint per level, diverging around "solid", the usual level, which
// stays plain so the days above and below it stand out: the --bad orange
// below it and the --good blue above, deeper the further from solid. On the
// card surface every pair keeps ΔE >= 11.8 under protan and deutan
// simulation (scripts/cvd-check.mjs; the red / yellow / green / purple set
// it replaces fell to 2.1 for limited vs strong under deutan), and the lines
// over it keep ΔE >= 41.
const RESILIENCE_LEVEL_TINTS = {
  limited: { color: "#e8743b59", label: "limited" },
  adequate: { color: "#e8743b29", label: "adequate" },
  strong: { color: "#5598e729", label: "strong" },
  exceptional: { color: "#5598e759", label: "exceptional" },
};

// Sleep recovery is what the level follows (r = 0.90 over three years of
// data, against 0.83 for daytime recovery, which moves with it at r = 0.96,
// and 0.00 for stress), so it is the main line, with the level as the
// background. Stress runs the other way (it rises with the day's high-stress
// minutes) and stays as a dashed line for telling a recovery drop from a
// load rise. Level ranges overlap in sleep recovery, so no threshold lines.
export function renderResilience(resilience, state) {
  const contributor = (key) => resilience.map((r) => ({ x: r.day, y: r.contributors?.[key] ?? null }));
  const levels = new Map(resilience.map((r) => [Date.parse(r.day), r.level]));
  renderTintKey("resilience-level-note", Object.values(RESILIENCE_LEVEL_TINTS));

  makeChart("chart-resilience", state.charts, {
    type: "line",
    data: {
      datasets: [
        {
          label: "Sleep recovery",
          data: contributor("sleep_recovery"),
          borderColor: SERIES_BLUE,
          backgroundColor: SERIES_BLUE,
          borderWidth: 3,
          pointRadius: 0,
          tension: 0.3,
          spanGaps: true,
        },
        {
          label: "Stress load",
          data: contributor("stress"),
          borderColor: SERIES_ORANGE,
          backgroundColor: SERIES_ORANGE,
          borderWidth: 1.5,
          borderDash: [5, 4],
          pointRadius: 0,
          tension: 0.3,
          spanGaps: true,
        },
      ],
    },
    options: {
      responsive: true,
      interaction: { mode: "index", intersect: false },
      scales: {
        x: TIME_SCALE,
        y: { grace: "5%", grid: { color: "#2a2d3a" } },
      },
      plugins: {
        tooltip: {
          callbacks: {
            label: (ctx) => `${ctx.dataset.label}: ${ctx.parsed.y == null ? "—" : Math.round(ctx.parsed.y)}`,
            footer: (items) => {
              const level = levels.get(items[0]?.parsed?.x);
              return level ? `Level: ${level}` : "";
            },
          },
        },
      },
    },
    plugins: [dayTints(new Map([...levels].flatMap(([ms, level]) =>
      RESILIENCE_LEVEL_TINTS[level] ? [[ms, RESILIENCE_LEVEL_TINTS[level].color]] : [])))],
  });
}

// Oura measures VO2 Max only now and then (often months apart), so a range
// usually holds a few points or none. The x axis spans the whole range rather
// than the points, and the note names the latest measurement even when it is
// older than the range.
export function renderVo2Max(vo2Max, latest, state) {
  const note = document.getElementById("vo2-note");
  if (note) {
    note.textContent = !latest ? "no measurement yet"
      : `${vo2Max.length ? "" : "none in this range · "}latest ${latest.vo2_max} (${latest.day})`;
  }
  makeChart("chart-vo2", state.charts, {
    type: "line",
    data: {
      datasets: [{
        label: "VO2 Max",
        data: vo2Max.map((r) => ({ x: r.day, y: r.vo2_max ?? r.score ?? null })),
        borderColor: SERIES_AQUA,
        backgroundColor: SERIES_AQUA,
        tension: 0.3,
        spanGaps: true,
        pointRadius: 4,
      }],
    },
    options: {
      responsive: true,
      scales: {
        x: { ...TIME_SCALE, min: state.rangeStart, max: state.rangeEnd },
        y: { grace: "10%", grid: { color: "#2a2d3a" } },
      },
      plugins: { legend: { display: false } },
    },
  });
}

export function renderCardioAge(cardiovascular_age, state) {
  makeChart("chart-cardio", state.charts, {
    type: "line",
    data: {
      datasets: [{
        label: "Vascular Age",
        data: cardiovascular_age.map((r) => ({ x: r.day, y: r.vascular_age ?? r.score ?? null })),
        borderColor: "#fb7185",
        backgroundColor: "#fb718522",
        tension: 0.3,
        spanGaps: true,
        pointRadius: 4,
      }],
    },
    options: {
      responsive: true,
      scales: { x: TIME_SCALE, y: { grid: { color: "#2a2d3a" } } },
      plugins: { legend: { display: false } },
    },
  });
}
