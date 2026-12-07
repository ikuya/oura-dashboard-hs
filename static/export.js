import { mainPeriod } from "./helpers.js";
import { READINESS_CONTRIBUTORS, SLEEP_CONTRIBUTORS } from "./charts/scores.js";
import { RESILIENCE_CONTRIBUTORS } from "./charts/vitals.js";
import { tagLabelsByDay, workoutsByDay, activityLabel, eventMinutes } from "./charts/events.js";

// One row per day of the selected range, built from what the dashboard already
// loaded, so the file holds exactly the numbers the charts are drawing.
// Stage durations add up every period of the day (the night plus naps); the
// clock times and vitals come from the main period alone, the same split the
// Bedtime / Wake and Nightly HRV charts make.

const minutes = (seconds) => seconds == null ? null : Math.round(seconds / 60);
const sumOf = (rows, field) =>
  rows.some((r) => r[field] != null)
    ? rows.reduce((total, r) => total + (r[field] ?? 0), 0)
    : null;

const DAILY_COLUMNS = [
  ["readiness_score", "readiness", (r) => r.score],
  ["sleep_score", "sleep", (r) => r.score],
  ["activity_score", "activity", (r) => r.score],
  ["steps", "activity", (r) => r.steps],
  ["active_calories", "activity", (r) => r.active_calories],
  ["high_activity_min", "activity", (r) => minutes(r.high_activity_time)],
  ["medium_activity_min", "activity", (r) => minutes(r.medium_activity_time)],
  ["low_activity_min", "activity", (r) => minutes(r.low_activity_time)],
  ["sedentary_min", "activity", (r) => minutes(r.sedentary_time)],
  ["inactivity_alerts", "activity", (r) => r.inactivity_alerts],
  ["stress_high_min", "stress", (r) => minutes(r.stress_high)],
  ["recovery_high_min", "stress", (r) => minutes(r.recovery_high)],
  ["stress_day_summary", "stress", (r) => r.day_summary],
  ["spo2_pct", "spo2", (r) => r.score],
  ["breathing_disturbance_index", "spo2", (r) => r.breathing_disturbance_index],
  ["temperature_deviation_c", "temperature", (r) => r.temperature_deviation ?? r.score],
  ["resilience_level", "resilience", (r) => r.level],
  ...RESILIENCE_CONTRIBUTORS.map(({ key }) =>
    [`resilience_${key}`, "resilience", (r) => r.contributors?.[key]]),
  ["vascular_age", "cardiovascular_age", (r) => r.vascular_age ?? r.score],
  ["vo2_max", "vo2_max", (r) => r.vo2_max ?? r.score],
  ...[["readiness", READINESS_CONTRIBUTORS], ["sleep", SLEEP_CONTRIBUTORS]].flatMap(([metric, contributors]) =>
    contributors.map(({ key }) => [`${metric}_${key}`, metric, (r) => r.contributors?.[key]])),
];

const SLEEP_COLUMNS = [
  ["bedtime_start", (_, main) => main?.bedtime_start],
  ["bedtime_end", (_, main) => main?.bedtime_end],
  ["total_sleep_min", (all) => minutes(sumOf(all, "total_sleep_duration"))],
  ["deep_sleep_min", (all) => minutes(sumOf(all, "deep_sleep_duration"))],
  ["rem_sleep_min", (all) => minutes(sumOf(all, "rem_sleep_duration"))],
  ["light_sleep_min", (all) => minutes(sumOf(all, "light_sleep_duration"))],
  ["awake_min", (all) => minutes(sumOf(all, "awake_time"))],
  ["sleep_efficiency", (_, main) => main?.efficiency],
  ["average_hrv_ms", (_, main) => main?.average_hrv],
  ["lowest_heart_rate", (_, main) => main?.lowest_heart_rate],
  ["average_heart_rate", (_, main) => main?.average_heart_rate],
  ["average_breath", (_, main) => main?.average_breath],
];

function csvField(v) {
  if (v == null) return "";
  const s = String(v);
  return /[",\r\n]/.test(s) ? `"${s.replaceAll('"', '""')}"` : s;
}

// What the user logged that day: tag labels, and each workout with its length.
const EVENT_COLUMNS = [
  ["tags", ({ tags }) => (tags ? [...tags].join("; ") : null)],
  ["workouts", ({ workouts }) => (workouts ? workouts.map(activityLabel).join("; ") : null)],
  ["workout_min", ({ workouts }) => (workouts ? workouts.reduce((t, w) => t + (eventMinutes(w) ?? 0), 0) : null)],
];

export function dailyCsvRows(data, periods, events = {}) {
  const tagsByDay = tagLabelsByDay(events.tags ?? []);
  const workoutDays = workoutsByDay(events.workouts ?? []);
  const byMetric = Object.fromEntries(
    Object.entries(data).map(([m, rows]) => [m, new Map(rows.map((r) => [r.day, r]))]));
  const periodsByDay = new Map();
  for (const p of periods) periodsByDay.set(p.day, [...(periodsByDay.get(p.day) ?? []), p]);
  const days = [...new Set([
    ...Object.values(data).flatMap((rows) => rows.map((r) => r.day)),
    ...periodsByDay.keys(),
  ])].sort();

  const header = ["day", ...DAILY_COLUMNS.map(([name]) => name), ...SLEEP_COLUMNS.map(([name]) => name),
                  ...EVENT_COLUMNS.map(([name]) => name)];
  const rows = days.map((day) => {
    const all = periodsByDay.get(day) ?? [];
    const main = mainPeriod(all);
    return [
      day,
      ...DAILY_COLUMNS.map(([, metric, value]) => {
        const r = byMetric[metric]?.get(day);
        return r ? value(r) : null;
      }),
      ...SLEEP_COLUMNS.map(([, value]) => value(all, main)),
      ...EVENT_COLUMNS.map(([, value]) => value({ tags: tagsByDay.get(day), workouts: workoutDays.get(day) })),
    ];
  });
  return [header, ...rows];
}

export function toCsv(rows) {
  return rows.map((row) => row.map(csvField).join(",")).join("\r\n") + "\r\n";
}

export function downloadCsv(filename, rows) {
  // The BOM lets Excel open the file as UTF-8.
  const blob = new Blob(["﻿", toCsv(rows)], { type: "text/csv;charset=utf-8" });
  const url = URL.createObjectURL(blob);
  const a = document.createElement("a");
  a.href = url;
  a.download = filename;
  document.body.appendChild(a);
  a.click();
  a.remove();
  URL.revokeObjectURL(url);
}
