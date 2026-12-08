import { formatDuration, mainPeriod, recordedZone } from "../helpers.js";
import { makeChart, TIME_SCALE, TIME_SCALE_MINUTE, SERIES_ORANGE, groupByDay } from "./common.js";
import { SLEEP_DEBT_DAYS, REGULARITY_DAYS, DEFAULT_SLEEP_TARGET_HOURS, SLEEP_TARGET_CHOICES,
         asleepByDay, sleepDebt, clockSpread } from "./sleepdebt.js";
import { recommendedWindow, bedtimeAgainstWindow, sleepTimeNote } from "./sleeptime.js";

// --- Sleep stages ---

// The Oura phase codes double as the y values of the hypnogram, which puts
// Deep at the bottom and Awake at the top, the way the Oura app draws it.
export const SLEEP_STAGES = [
  { code: 1, key: "deep",  label: "Deep",  color: "#4338ca", field: "deep_sleep_duration" },
  { code: 2, key: "light", label: "Light", color: "#38bdf8", field: "light_sleep_duration" },
  // REM was lavender, which a deuteranope confuses with Light's sky blue
  // (ΔE 5.2); magenta clears every other stage by ΔE 17+.
  { code: 3, key: "rem",   label: "REM",   color: "#d55181", field: "rem_sleep_duration" },
  { code: 4, key: "awake", label: "Awake", color: "#fbbf24", field: "awake_time" },
];

const STAGE_BY_CODE = Object.fromEntries(SLEEP_STAGES.map((s) => [s.code, s]));
const EPOCH_MS = 5 * 60 * 1000;

// `sleep_phase_5_min` is one digit per 5 minutes starting at bedtime_start.
// A stepped line holds each point's level until the next one, so a closing
// point is appended or the final epoch would not be drawn.
export function hypnogramPoints(period) {
  const phases = period?.sleep_phase_5_min;
  if (!phases) return [];
  const start = new Date(period.bedtime_start).getTime();
  const points = [];
  for (let i = 0; i < phases.length; i++) {
    const code = Number(phases[i]);
    if (STAGE_BY_CODE[code]) {
      points.push({ x: new Date(start + i * EPOCH_MS).toISOString(), y: code });
    }
  }
  if (points.length > 0) {
    points.push({
      x: new Date(start + phases.length * EPOCH_MS).toISOString(),
      y: points[points.length - 1].y,
    });
  }
  return points;
}

// On the hypnogram the stage colours own the hue, so the overlays are neutral
// ink told apart by dash pattern: an orange heart rate line would sit ΔE 11.6
// from REM's magenta.
const HRV_OVERLAY = "#e2e4ed";
const HR_OVERLAY = "#9ca3af";

// A 5-minute series ({timestamp, interval, items}) as chart points. The ring
// reports null while it has no reading (typically the first half hour), which
// stays a gap rather than being bridged.
function seriesPoints(series) {
  if (!series?.timestamp || !Array.isArray(series.items)) return [];
  const start = new Date(series.timestamp).getTime();
  const step = (series.interval ?? 300) * 1000;
  return series.items.map((y, i) => ({ x: new Date(start + i * step).toISOString(), y }));
}

function vitalOverlay(label, points, color, axis, borderDash = []) {
  return {
    label,
    data: points,
    yAxisID: axis,
    borderColor: color + "b3",
    borderDash,
    borderWidth: 1.5,
    pointRadius: 0,
    tension: 0.3,
    fill: false,
  };
}

// A right-hand axis for an overlay, hidden when the period has no readings
// (most naps), so an empty axis does not eat into the plot.
function overlayAxis(title, points) {
  return {
    position: "right",
    display: points.some((p) => p.y != null),
    grid: { drawOnChartArea: false },
    title: { display: true, text: title },
  };
}

export function renderHypnogram(period, state) {
  // The axis reads the clock where the night was slept, not the browser's:
  // after a trip a night abroad keeps the bedtime the scatter shows for it.
  const x = { ...TIME_SCALE_MINUTE, adapters: { date: { zone: recordedZone(period?.bedtime_start) } } };
  const hrv = seriesPoints(period?.hrv);
  const hr = seriesPoints(period?.heart_rate);
  makeChart("chart-sleep-stages", state.charts, {
    type: "line",
    data: {
      datasets: [
        {
          label: "Sleep stage",
          data: hypnogramPoints(period),
          stepped: "after",
          pointRadius: 0,
          borderWidth: 2,
          borderColor: "#6b7280",
          segment: {
            borderColor: (ctx) => STAGE_BY_CODE[ctx.p0.parsed.y]?.color ?? "#6b7280",
          },
          fill: false,
        },
        vitalOverlay("HRV", hrv, HRV_OVERLAY, "yHrv"),
        vitalOverlay("Heart rate", hr, HR_OVERLAY, "yHr", [5, 4]),
      ],
    },
    options: {
      responsive: true,
      interaction: { mode: "x", intersect: false },
      scales: {
        x,
        // Ticks have to land on whole phase codes for the callback to name
        // them, so the range is padded outwards rather than set to 0.5..4.5.
        y: {
          min: 0,
          max: 5,
          grid: { color: "#2a2d3a" },
          ticks: { stepSize: 1, callback: (v) => STAGE_BY_CODE[v]?.label ?? "" },
        },
        yHrv: overlayAxis("HRV (ms)", hrv),
        yHr: overlayAxis("HR (bpm)", hr),
      },
      plugins: {
        // The stages are named on the axis; the legend is for toggling the overlays.
        legend: {
          position: "top",
          labels: { filter: (item, data) => item.datasetIndex > 0 && data.datasets[item.datasetIndex].data.length > 0 },
        },
        tooltip: {
          filter: (item) => item.parsed.y != null,
          callbacks: {
            label: (ctx) => ctx.datasetIndex === 0
              ? STAGE_BY_CODE[ctx.parsed.y]?.label ?? ""
              : `${ctx.dataset.label}: ${Math.round(ctx.parsed.y)} ${ctx.dataset.yAxisID === "yHrv" ? "ms" : "bpm"}`,
          },
        },
      },
      animation: false,
    },
  });
}

// The stages that count as sleep, i.e. all but Awake.
const ASLEEP_STAGES = SLEEP_STAGES.filter((s) => s.key !== "awake");
const AVG_SLEEP_COLOR = "#e2e4ed";

// One bar per day. A day can hold several periods (a long sleep plus naps) and
// the bar is the night as a whole, so they are summed; the full bar height is
// then time_in_bed. These totals come from the duration fields rather than the
// 5-minute phase string, so they differ from the hypnogram by a few percent.
// A horizontal line marks the range's mean total sleep (the bars less Awake),
// over the days that have any.
export function renderStageDurations(periods, state) {
  const byDay = new Map();
  for (const p of periods) {
    const row = byDay.get(p.day) ?? {};
    for (const s of SLEEP_STAGES) row[s.key] = (row[s.key] ?? 0) + (p[s.field] ?? 0);
    byDay.set(p.day, row);
  }
  const days = [...byDay.keys()].sort();

  const asleep = days
    .map((d) => ASLEEP_STAGES.reduce((sum, s) => sum + byDay.get(d)[s.key], 0))
    .filter((v) => v > 0);
  const meanAsleep = asleep.length > 0 ? asleep.reduce((a, b) => a + b, 0) / asleep.length : null;
  const note = document.getElementById("stage-duration-note");
  if (note) {
    note.textContent = meanAsleep == null
      ? ""
      : `avg total sleep ${formatDuration(meanAsleep)} (${asleep.length} nights)`;
  }

  const stageBars = SLEEP_STAGES.map((s) => ({
    label: s.label,
    data: days.map((d) => ({ x: d, y: byDay.get(d)[s.key] / 3600 })),
    backgroundColor: s.color + "cc",
    borderColor: s.color,
    borderWidth: 1,
    order: 1,
  }));
  // A stack of its own, so the y stacking of the stages does not add the
  // line on top of them.
  const meanLine = {
    type: "line",
    label: "Avg total sleep",
    data: meanAsleep == null ? [] : days.map((d) => ({ x: d, y: meanAsleep / 3600 })),
    stack: "avg",
    borderColor: AVG_SLEEP_COLOR + "cc",
    borderDash: [6, 4],
    borderWidth: 1.5,
    pointRadius: 0,
    backgroundColor: AVG_SLEEP_COLOR,
    fill: false,
    order: 0,
  };

  makeChart("chart-sleep-stage-duration", state.charts, {
    type: "bar",
    data: { datasets: [...stageBars, meanLine] },
    options: {
      responsive: true,
      interaction: { mode: "index", intersect: false },
      scales: {
        x: { ...TIME_SCALE, stacked: true },
        y: {
          stacked: true,
          beginAtZero: true,
          grid: { color: "#2a2d3a" },
          ticks: { callback: (v) => `${v}h` },
        },
      },
      plugins: {
        legend: { position: "top" },
        tooltip: {
          // The mean is the same on every day and already in the heading.
          filter: (item) => item.datasetIndex < stageBars.length,
          callbacks: {
            label: (ctx) =>
              `${ctx.dataset.label}: ${formatDuration(ctx.parsed.y * 3600)}`,
          },
        },
      },
    },
  });
}

// --- Bedtime / wake ---

const BEDTIME_COLOR = "#6366f1";
const WAKE_COLOR = "#fbbf24";
const NAP_COLOR = "#9ca3af";

// Hours since the noon before, on the wall clock where the period was recorded:
// 23:30 -> 11.5, 07:00 the next morning -> 19. The offset in the timestamp is
// deliberately ignored rather than converted to the browser's zone, so a night
// abroad reads as the local time it was slept. Matches clockAt in src/Advice.hs.
function wallClockHours(iso) {
  const m = /T(\d{2}):(\d{2})/.exec(iso ?? "");
  if (!m) return null;
  const h = Number(m[1]) + Number(m[2]) / 60;
  return h < 12 ? h + 24 : h;
}

export function clockLabel(hours) {
  const minutes = Math.round(hours * 60);
  return `${String(Math.floor(minutes / 60) % 24).padStart(2, "0")}:${String(minutes % 60).padStart(2, "0")}`;
}

function median(values) {
  if (values.length === 0) return null;
  const sorted = [...values].sort((a, b) => a - b);
  const mid = Math.floor(sorted.length / 2);
  return sorted.length % 2 ? sorted[mid] : (sorted[mid - 1] + sorted[mid]) / 2;
}


// One row per day: the main period as the bar, the other periods as naps.
// `main` is null on a day with naps only, or whose main period's timestamps
// do not parse; such a day gets a nap marker but no bar.
export function bedtimeWakeRows(periods) {
  const byDay = groupByDay(periods);
  return [...byDay.keys()].sort().map((day) => {
    const all = byDay.get(day);
    const main = mainPeriod(all) ?? null;
    const naps = all.filter((p) => p !== main);
    const bed = wallClockHours(main?.bedtime_start);
    let wake = wallClockHours(main?.bedtime_end);
    if (bed == null || wake == null) return { day, main: null, naps };
    // Both ends are hours since noon, so the end can only come out earlier
    // when the period crosses noon; it then belongs to the next day.
    if (wake < bed) wake += 24;
    const onset = Math.min(bed + (main.latency ?? 0) / 3600, wake);
    return { day, main, bed, onset, wake, naps };
  });
}

function bedtimeWakeTooltip(row, recommended) {
  const lines = row.main ? [
    `In bed  ${clockLabel(row.bed)} – ${clockLabel(row.wake)}  (${formatDuration(row.main.time_in_bed)})`,
    `Asleep  ${clockLabel(row.onset)}  (latency ${row.main.latency == null ? "—" : formatDuration(row.main.latency)})`,
  ] : [];
  if (recommended) {
    const against = row.main ? `  (${bedtimeAgainstWindow(row.bed, recommended)})` : "";
    lines.push(`Recommended  ${clockLabel(recommended.from)} – ${clockLabel(recommended.to)}${against}`);
  }
  for (const n of row.naps) {
    const s = wallClockHours(n.bedtime_start);
    const e = wallClockHours(n.bedtime_end);
    if (s == null || e == null) continue;
    lines.push(`Nap  ${clockLabel(s)} – ${clockLabel(e)}  (${formatDuration(n.time_in_bed)})`);
  }
  return lines;
}

// Oura's recommended window is a pale outlined band over each day's bar
// (against the bars and the card, ΔE 18 or more; scripts/cvd-check.mjs).
const RECOMMENDED_COLOR = "#e2e4ed";

export function renderBedtimeWake(periods, sleepTime, state) {
  const windows = new Map(sleepTime.flatMap((r) => {
    const w = recommendedWindow(r);
    return w ? [[r.day, w]] : [];
  }));
  const note = document.getElementById("bedtime-note");
  if (note) note.textContent = sleepTimeNote(sleepTime);
  const allRows = bedtimeWakeRows(periods);
  const byDay = new Map(allRows.map((r) => [r.day, r]));
  const rows = allRows.filter((r) => r.main);

  // The axis is fitted to the main periods only; naps are marked on the top
  // edge instead of at their time, or an afternoon nap would stretch the axis
  // and squash every night.
  // The bounds are snapped to the tick step, or Chart.js adds an off-step tick
  // at each end that crowds its neighbour.
  const froms = [...rows.map((r) => r.bed), ...[...windows.values()].map((w) => w.from)];
  const lo = froms.length ? Math.min(...froms) - 0.5 : 21;
  const hi = rows.length ? Math.max(...rows.map((r) => r.wake)) + 0.5 : 33;
  const step = hi - lo > 12 ? 2 : 1;
  const min = Math.floor(lo / step) * step;
  const max = Math.ceil(hi / step) * step;
  const first = rows[0]?.day;
  const last = rows[rows.length - 1]?.day;
  const onsetMedian = median(rows.map((r) => r.onset));
  const wakeMedian = median(rows.map((r) => r.wake));
  const medianLine = (label, value, color) => ({
    type: "line",
    label: `${label} median ${clockLabel(value)}`,
    data: [{ x: first, y: value }, { x: last, y: value }],
    borderColor: color,
    borderDash: [6, 4],
    borderWidth: 1.5,
    pointRadius: 0,
    order: 0,
  });

  makeChart("chart-bedtime-wake", state.charts, {
    type: "bar",
    data: {
      datasets: [
        {
          label: "In bed",
          data: rows.map((r) => ({ x: r.day, y: [r.bed, r.wake] })),
          backgroundColor: BEDTIME_COLOR + "59",
          borderSkipped: false,
          grouped: false,
          order: 2,
        },
        {
          label: "Asleep",
          data: rows.map((r) => ({ x: r.day, y: [r.onset, r.wake] })),
          backgroundColor: BEDTIME_COLOR,
          borderSkipped: false,
          grouped: false,
          order: 1,
        },
        ...(windows.size === 0 ? [] : [{
          label: "Recommended bedtime",
          data: [...windows].map(([day, w]) => ({ x: day, y: [w.from, w.to] })),
          backgroundColor: RECOMMENDED_COLOR + "40",
          borderColor: RECOMMENDED_COLOR,
          borderWidth: 1,
          borderSkipped: false,
          grouped: false,
          order: 0,
        }]),
        {
          type: "scatter",
          label: "Nap",
          data: allRows.filter((r) => r.naps.length > 0).map((r) => ({ x: r.day, y: min })),
          backgroundColor: NAP_COLOR,
          pointRadius: 4,
          clip: false,
          order: 0,
        },
        ...(onsetMedian == null ? [] : [
          medianLine("Sleep onset", onsetMedian, BEDTIME_COLOR),
          medianLine("Wake", wakeMedian, WAKE_COLOR),
        ]),
      ],
    },
    options: {
      responsive: true,
      interaction: { mode: "x", intersect: false },
      scales: {
        x: TIME_SCALE,
        // Reversed so time runs downwards: the night at the top, the morning below.
        y: {
          reverse: true,
          min,
          max,
          grid: { color: "#2a2d3a" },
          ticks: { stepSize: step, callback: (v) => clockLabel(v) },
        },
      },
      plugins: {
        // `order` sets the drawing order, which the legend would follow too.
        legend: { position: "top", labels: { sort: (a, b) => a.datasetIndex - b.datasetIndex } },
        tooltip: {
          // Every dataset at the hovered day says the same thing, so the bar
          // (or, failing that, the nap marker) speaks for the whole day.
          filter: (item, _i, items) =>
            item === items.find((it) => byDay.has(it.raw?.x) && it.dataset.type !== "line"),
          callbacks: {
            label: (ctx) => bedtimeWakeTooltip(byDay.get(ctx.raw.x), windows.get(ctx.raw.x)),
          },
        },
      },
    },
  });
}

// --- Sleep debt / regularity ---

const DEBT_COLOR = SERIES_ORANGE;
const TARGET_STORAGE_KEY = "sleepTargetHours";

// The target is a per-viewer preference, so it lives in localStorage; a
// private window (where storage throws) just keeps the default.
export function sleepTargetHours() {
  try {
    const v = Number(localStorage.getItem(TARGET_STORAGE_KEY));
    if (SLEEP_TARGET_CHOICES.includes(v)) return v;
  } catch { /* storage unavailable */ }
  return DEFAULT_SLEEP_TARGET_HOURS;
}

function storeSleepTarget(hours) {
  try { localStorage.setItem(TARGET_STORAGE_KEY, String(hours)); } catch { /* storage unavailable */ }
}

// Wires the ‹ › buttons that step the target through SLEEP_TARGET_CHOICES;
// `onChange` redraws with the new one.
export function setupSleepTarget(onChange) {
  const label = document.getElementById("sleep-target-label");
  const show = () => { label.textContent = `${sleepTargetHours()}h`; };
  const step = (delta) => {
    const i = SLEEP_TARGET_CHOICES.indexOf(sleepTargetHours());
    const next = SLEEP_TARGET_CHOICES[Math.min(SLEEP_TARGET_CHOICES.length - 1, Math.max(0, i + delta))];
    storeSleepTarget(next);
    show();
    onChange();
  };
  document.getElementById("sleep-target-down").addEventListener("click", () => step(-1));
  document.getElementById("sleep-target-up").addEventListener("click", () => step(1));
  show();
}

const spreadLabel = (hours) => (hours == null ? "—" : `±${Math.round(hours * 60)}m`);

// One row per night: the sleep debt and the spread of bedtime / wake over the
// windows ending that day. Each window reaches back before the day, so
// `historyPeriods` must start SLEEP_DEBT_DAYS before the first day wanted.
export function sleepDebtRows(historyPeriods, targetHours) {
  const asleep = asleepByDay(historyPeriods);
  const clocks = bedtimeWakeRows(historyPeriods).filter((r) => r.main);
  const beds = new Map(clocks.map((r) => [r.day, r.bed]));
  const wakes = new Map(clocks.map((r) => [r.day, r.wake]));
  const spreads = (byDay, day) => Object.fromEntries(REGULARITY_DAYS.map((n) => [n, clockSpread(byDay, day, n)]));
  return [...asleep.keys()].sort().map((day) => ({
    day,
    asleep: asleep.get(day),
    debt: sleepDebt(asleep, day, targetHours * 3600),
    bed: spreads(beds, day),
    wake: spreads(wakes, day),
  }));
}

// The chart under Bedtime / Wake, and the line under the Sleep card for the
// latest night. `sleepHistory` (daily sleep records) gives the Timing
// contributor, Oura's own view of the same regularity, for the tooltip.
export function renderSleepDebt(historyPeriods, sleepHistory, state) {
  const target = sleepTargetHours();
  const allRows = sleepDebtRows(historyPeriods, target);
  const rows = allRows.filter((r) => r.day >= state.rangeStart);
  const byDay = new Map(rows.map((r) => [r.day, r]));
  const timing = new Map(sleepHistory.map((r) => [r.day, r.contributors?.timing]));
  const [shortWindow, longWindow] = REGULARITY_DAYS;

  const card = document.getElementById("card-sleep-debt");
  const latest = allRows[allRows.length - 1];
  if (card) {
    card.textContent = latest?.debt == null ? ""
      : `Debt ${SLEEP_DEBT_DAYS}d ${formatDuration(latest.debt)} · Bed ${spreadLabel(latest.bed[shortWindow])} (${shortWindow}d)`;
  }

  const spreadLine = (label, field, color) => ({
    label: `${label} SD (${longWindow}d)`,
    data: rows.map((r) => ({ x: r.day, y: r[field][longWindow] == null ? null : r[field][longWindow] * 60 })),
    yAxisID: "ySpread",
    borderColor: color,
    backgroundColor: color + "22",
    pointRadius: 2,
    tension: 0.3,
    spanGaps: true,
    fill: false,
  });

  makeChart("chart-sleep-debt", state.charts, {
    type: "line",
    data: {
      datasets: [
        {
          label: `Sleep debt (${SLEEP_DEBT_DAYS}d, target ${target}h)`,
          data: rows.map((r) => ({ x: r.day, y: r.debt == null ? null : r.debt / 3600 })),
          yAxisID: "yDebt",
          borderColor: DEBT_COLOR,
          backgroundColor: DEBT_COLOR + "33",
          pointRadius: 3,
          tension: 0.3,
          spanGaps: true,
          fill: "origin",
        },
        spreadLine("Bedtime", "bed", BEDTIME_COLOR),
        spreadLine("Wake", "wake", WAKE_COLOR),
      ],
    },
    options: {
      responsive: true,
      interaction: { mode: "index", intersect: false },
      scales: {
        x: TIME_SCALE,
        yDebt: {
          position: "left",
          beginAtZero: true,
          grid: { color: "#2a2d3a" },
          title: { display: true, text: "Debt (h)" },
        },
        ySpread: {
          position: "right",
          beginAtZero: true,
          grid: { drawOnChartArea: false },
          title: { display: true, text: "SD (min)" },
        },
      },
      plugins: {
        legend: { position: "top" },
        tooltip: {
          callbacks: {
            label: (ctx) => {
              const y = ctx.parsed.y;
              if (y == null) return `${ctx.dataset.label}: —`;
              return ctx.dataset.yAxisID === "yDebt"
                ? `Debt: ${formatDuration(y * 3600)}`
                : `${ctx.dataset.label}: ±${Math.round(y)}m`;
            },
            footer: (items) => {
              const day = items[0]?.raw?.x;
              const r = byDay.get(day);
              if (!r) return "";
              const t = timing.get(day);
              return [
                `Asleep: ${formatDuration(r.asleep)}`,
                `${shortWindow}d SD: bed ${spreadLabel(r.bed[shortWindow])}, wake ${spreadLabel(r.wake[shortWindow])}`,
                ...(t == null ? [] : [`Timing contributor: ${t}`]),
              ];
            },
          },
        },
      },
    },
  });
}
