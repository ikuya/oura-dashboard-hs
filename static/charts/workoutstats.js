// The workout sums behind the Workouts charts. Free of DOM and Chart.js so
// `node --test` can run it.
import { addDaysStr, rangeDays } from "./days.js";

// The activities drawn in their own colour; everything else is "other".
export const WORKOUT_TYPES = ["walking", "cycling", "strengthTraining", "other"];

export const workoutType = (w) => (WORKOUT_TYPES.includes(w.activity) ? w.activity : "other");

const minutesOf = (w) => (w.start_datetime && w.end_datetime
  ? (Date.parse(w.end_datetime) - Date.parse(w.start_datetime)) / 60000 : 0);

// What a week can be summed in. Oura reports a distance for few workouts, so
// that one is mostly a floor.
export const WEEKLY_MEASURES = [
  { key: "count", label: "Count", unit: "", value: () => 1 },
  { key: "minutes", label: "Time", unit: "min", value: minutesOf },
  { key: "km", label: "Distance", unit: "km", value: (w) => (w.distance ?? 0) / 1000 },
  { key: "kcal", label: "Calories", unit: "kcal", value: (w) => w.calories ?? 0 },
];

// The Monday of `day`'s week.
export const weekStart = (day) =>
  addDaysStr(day, -((new Date(`${day}T00:00:00Z`).getUTCDay() + 6) % 7));

// Every week touching `start`..`end`, whole weeks from Monday, each with its
// per-type sum of `value` over the workouts up to `end`.
export function weeklyTotals(workouts, value, start, end) {
  const zero = () => Object.fromEntries(WORKOUT_TYPES.map((t) => [t, 0]));
  const weeks = new Map();
  for (let w = weekStart(start); w <= end; w = addDaysStr(w, 7)) weeks.set(w, zero());
  for (const workout of workouts) {
    const sums = workout.day <= end ? weeks.get(weekStart(workout.day)) : undefined;
    if (sums) sums[workoutType(workout)] += value(workout);
  }
  return [...weeks].map(([week, totals]) => ({ week, totals, partial: addDaysStr(week, 6) > end }));
}

// How many days running, ending on `day`, had a workout. Counting stops at
// MAX_STREAK, the "3 or more" group.
export const MAX_STREAK = 3;

export function streakOn(workoutDays, day) {
  let n = 0;
  while (n < MAX_STREAK && workoutDays.has(addDaysStr(day, -n))) n++;
  return n;
}

// Groups the days whose next morning falls in `start`..`end` (as the tag
// effects do) by their streak, and averages each outcome over those mornings.
// `outcomes` maps a name to a Map of day → value; `warningDays` are the
// early-warning mornings, counted per group.
export function recoveryByStreak(workouts, outcomes, warningDays, start, end) {
  const workoutDays = new Set(workouts.map((w) => w.day));
  const warned = new Set(warningDays);
  const causeDays = rangeDays(addDaysStr(start, -1), addDaysStr(end, -1));
  const streaks = new Map(causeDays.map((d) => [d, streakOn(workoutDays, d)]));
  return Array.from({ length: MAX_STREAK + 1 }, (_, streak) => {
    const mornings = causeDays.filter((d) => streaks.get(d) === streak).map((d) => addDaysStr(d, 1));
    const means = Object.fromEntries(Object.entries(outcomes).map(([name, byDay]) => {
      const values = mornings.flatMap((d) => (byDay.has(d) ? [byDay.get(d)] : []));
      const mean = values.length ? values.reduce((a, b) => a + b, 0) / values.length : null;
      return [name, { mean, n: values.length }];
    }));
    return { streak, days: mornings.length, warnings: mornings.filter((d) => warned.has(d)).length, means };
  });
}
