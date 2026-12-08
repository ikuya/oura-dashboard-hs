import { scoreClass, scoreLabel, formatDuration } from "../helpers.js";
import { BASELINE_DAYS, baselineMean } from "./baseline.js";
import { READINESS_CONTRIBUTORS, SLEEP_CONTRIBUTORS, lowestContributors } from "./scores.js";
import { stressMinutes } from "./stress.js";
import { WARNING_SIGNALS, WARNING_BASELINE_DAYS } from "./earlywarning.js";
import { addDaysStr, dayWithWeekday } from "./common.js";
import { longNonWear } from "./rhythm.js";

// --- Today's cards ---

const neutralFormat = (v) => (v == null ? "—" : Math.round(v));

// The latest record's value, and how far it sits from the mean of the
// BASELINE_DAYS before it. `better` colours the difference: "higher", "lower",
// or null where neither direction is good (temperature deviation).
function updateCard(prefix, records, {
  value = (r) => r.score,
  format = neutralFormat,
  formatDelta = (d) => String(Math.round(d)),
  better = "higher",
  colored = true,
  history = records,
} = {}) {
  if (!records || records.length === 0) return;
  const last = records[records.length - 1];
  const v = value(last) ?? null;
  const el = document.getElementById(`card-${prefix}`);
  const dateEl = document.getElementById(`card-${prefix}-date`);
  const deltaEl = document.getElementById(`card-${prefix}-delta`);
  if (!el) return;
  el.textContent = format(v);
  el.className = `card-value ${colored ? scoreClass(v) : "score-neutral"}`;
  const label = colored ? scoreLabel(v) : null;
  if (dateEl) dateEl.textContent = [last.day, label].filter(Boolean).join(" · ");
  if (!deltaEl) return;

  const baseline = v == null ? null
    : baselineMean(history, value, last.day);
  if (baseline == null) {
    deltaEl.textContent = "";
    return;
  }
  const shown = formatDelta(v - baseline);
  const zero = Number.parseFloat(shown) === 0;
  const sign = zero ? "±" : v > baseline ? "+" : "";
  const arrow = zero ? "" : v > baseline ? " ↑" : " ↓";
  const good = better === "higher" ? v > baseline : better === "lower" ? v < baseline : null;
  deltaEl.textContent = `${sign}${shown}${arrow} vs ${BASELINE_DAYS}d avg`;
  deltaEl.className = `card-delta ${zero || good == null ? "" : good ? "delta-good" : "delta-bad"}`;
}

function updateDragNote(prefix, records, contributors) {
  const el = document.getElementById(`card-${prefix}-drag`);
  if (!el) return;
  const lowest = lowestContributors(records?.[records.length - 1], contributors);
  el.textContent = lowest.length
    ? `Low: ${lowest.map((c) => `${c.short} ${c.value}`).join(", ")}`
    : "";
}

// A low activity score after hours without the ring may say nothing else.
function updateNonWearNote(record) {
  const el = document.getElementById("card-activity-drag");
  if (el) {
    el.textContent = longNonWear(record)
      ? `⚠ Not worn ${(record.non_wear_time / 3600).toFixed(1)} h` : "";
  }
}

// `vitals` and `vitalsHistory` are nightlyVitalsRows() of the range and of the
// longer history.
export function renderCards(data, history, vitals, vitalsHistory) {
  const { sleep = [], readiness = [], activity = [], stress = [],
          spo2 = [], temperature = [] } = data;
  const past = (metric) => history[metric] ?? [];
  const tempDev = (r) => r.temperature_deviation ?? r.score;

  updateCard("sleep", sleep, { history: past("sleep") });
  updateCard("readiness", readiness, { history: past("readiness") });
  updateDragNote("sleep", sleep, SLEEP_CONTRIBUTORS);
  updateDragNote("readiness", readiness, READINESS_CONTRIBUTORS);
  updateCard("activity", activity, { history: past("activity") });
  updateNonWearNote(activity.at(-1));
  updateCard("stress", stress, {
    history: past("stress"),
    value: stressMinutes,
    format: (v) => v == null ? "—" : formatDuration(v * 60),
    formatDelta: (d) => `${Math.round(d)}m`,
    better: "lower",
    colored: false,
  });
  updateCard("spo2", spo2, {
    history: past("spo2"),
    format: (v) => v == null ? "—" : `${v.toFixed(1)}%`,
    formatDelta: (d) => d.toFixed(1),
    colored: false,
  });
  updateCard("temp", temperature, {
    history: past("temperature"),
    value: tempDev,
    format: (v) => v == null ? "—" : (v > 0 ? `+${v.toFixed(2)}` : v.toFixed(2)),
    formatDelta: (d) => d.toFixed(2),
    better: null,
    colored: false,
  });
  updateCard("hrv", vitals, {
    history: vitalsHistory,
    value: (r) => r.hrv,
    format: (v) => v == null ? "—" : `${Math.round(v)}ms`,
    colored: false,
  });
}

// --- Early-warning banner ---

// A warning older than this, counted back from the range's last day, is not
// news any more; the chart bands still show it.
const WARNING_RECENT_DAYS = 2;

const SIGNAL_BY_KEY = Object.fromEntries(WARNING_SIGNALS.map((s) => [s.key, s]));

function signalText({ key, value, mean }) {
  const { label, unit, digits } = SIGNAL_BY_KEY[key];
  const fmt = (v) => (key === "temperature_deviation" && v > 0 ? "+" : "") + v.toFixed(digits);
  return `${label} ${fmt(value)}${unit === "°C" ? "" : " "}${unit} (usual ${fmt(mean)})`;
}

// Under the header: the latest warning of the range if it is recent, and how
// many warning days the range holds. Worded as "unlike usual", never as an
// illness: the signals also move after a late night, alcohol or a hard day.
export function renderHealthWarning(warnings, rangeEnd) {
  const el = document.getElementById("health-warning");
  if (!el) return;
  const latest = warnings[warnings.length - 1];
  if (!latest || latest.day < addDaysStr(rangeEnd, -WARNING_RECENT_DAYS)) {
    el.classList.add("hidden");
    el.textContent = "";
    return;
  }
  const more = warnings.length > 1 ? ` ${warnings.length} such days in this range are shaded on the charts.` : "";
  el.textContent =
    `⚠ Unlike your usual on ${dayWithWeekday(latest.day)}: ${latest.deviations.map(signalText).join(", ")}.` +
    ` "Usual" is the mean of the ${WARNING_BASELINE_DAYS} days before. Not a diagnosis — a cue to rest and see how you feel.${more}`;
  el.classList.remove("hidden");
}
