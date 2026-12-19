// The dashboard's charts, one module per section under charts/: common.js
// (Chart.js defaults and shared parts), baseline.js (the trailing averages),
// cards.js (with earlywarning.js), scores.js, sleep.js (with sleepdebt.js), vitals.js, correlation.js (with stats.js), events.js,
// stress.js, activity.js and workouts.js (with workoutstats.js). This module only draws them all for the selected
// range.
import { SERIES_BLUE, SERIES_ORANGE, SERIES_AQUA } from "./charts/common.js";
import { renderCards, renderHealthWarning } from "./charts/cards.js";
import { earlyWarnings } from "./charts/earlywarning.js";
import { rangeDays, valuesByDay } from "./charts/common.js";
import { renderScores, renderSleepQuality, renderContributorHeatmap,
         READINESS_CONTRIBUTORS, SLEEP_CONTRIBUTORS } from "./charts/scores.js";
import { renderStageDurations, renderBedtimeWake, renderSleepDebt } from "./charts/sleep.js";
import { nightlyVitalsRows, renderNightlyVitals, renderSpo2, renderTemperature,
         renderHeartRate, renderResilience, renderCardioAge, renderVo2Max } from "./charts/vitals.js";
import { renderBedtimeScore, renderWeekdayAverages, renderNextDay } from "./charts/correlation.js";
import { renderEventTimeline, renderTagEffects } from "./charts/events.js";
import { renderStressRecovery } from "./charts/stress.js";
import { renderActivityBreakdown, renderSteps, renderActivityRhythm } from "./charts/activity.js";
import { renderWorkoutWeeks, renderWorkoutHeartRate, renderWorkoutRecovery } from "./charts/workouts.js";

// The past year, for the correlation scatters: null while it is loading, and
// an empty one marked `failed` when the load did not succeed.
const lastYearSource = (state) => (state.lastYear
  ? { metrics: state.lastYear.metrics, periods: state.lastYear.sleepPeriods }
  : state.lastYearFailed ? { failed: true, metrics: {}, periods: [] } : null);

// The scatters that do not follow the selected range.
export function renderLastYear(state) {
  const source = lastYearSource(state);
  renderBedtimeScore(source, state);
  renderNextDay(source, state);
}

// `data` and `state.sleepPeriods` cover the selected range; `state.history`
// holds the same series reaching back far enough for the baselines.
export function renderAll(data, hrData, state) {
  const { sleep = [], readiness = [], activity = [], stress = [],
          spo2 = [], temperature = [], resilience = [],
          cardiovascular_age = [], vo2_max = [] } = data;
  const history = state.history?.metrics ?? data;
  const past = (metric) => history[metric] ?? [];
  const periods = state.sleepPeriods ?? [];
  const vitalsHistory = nightlyVitalsRows(state.history?.sleepPeriods ?? periods);

  renderCards(data, history, nightlyVitalsRows(periods), vitalsHistory);

  // Each signal by day, reaching WARNING_BASELINE_DAYS before the range.
  const warnings = earlyWarnings({
    temperature_deviation: valuesByDay(past("temperature"), (r) => r.temperature_deviation),
    average_hrv: valuesByDay(vitalsHistory, (r) => r.hrv),
    lowest_heart_rate: valuesByDay(vitalsHistory, (r) => r.lowest),
    average_breath: valuesByDay(vitalsHistory, (r) => r.breath),
  }, rangeDays(state.rangeStart, state.rangeEnd));
  const warningDays = warnings.map((w) => w.day);
  renderHealthWarning(warnings, state.rangeEnd);

  renderScores(readiness, sleep, activity, history, state);
  renderContributorHeatmap("heatmap-readiness", readiness, READINESS_CONTRIBUTORS, state);
  renderContributorHeatmap("heatmap-sleep", sleep, SLEEP_CONTRIBUTORS, state);
  renderSleepQuality(sleep, readiness, state);

  renderStageDurations(periods, state);
  renderBedtimeWake(periods, state);
  renderSleepDebt(state.history?.sleepPeriods ?? periods, past("sleep"), state);
  renderNightlyVitals(periods, vitalsHistory, state, warningDays);
  renderWeekdayAverages([
    { label: "Readiness", records: readiness, color: SERIES_AQUA },
    { label: "Sleep", records: sleep, color: SERIES_BLUE },
    { label: "Activity", records: activity, color: SERIES_ORANGE },
  ], state);
  renderLastYear(state);
  const events = state.events ?? {};
  renderEventTimeline(events, state);
  renderTagEffects(events, { metrics: history, periods: state.history?.sleepPeriods ?? periods }, state);

  const workouts = events.workouts ?? [];
  renderWorkoutWeeks(workouts, state);
  renderWorkoutHeartRate(workouts, state.workoutHeartrate, state);
  renderWorkoutRecovery(workouts, { metrics: history, periods: state.history?.sleepPeriods ?? periods },
                        warningDays, state);

  renderStressRecovery(stress, past("stress"), state);
  renderActivityBreakdown(activity, past("activity"), state);
  renderSteps(activity, past("activity"), state);
  renderActivityRhythm(activity, state);

  renderSpo2(spo2, state);
  renderTemperature(temperature, state, warningDays);
  renderHeartRate(hrData, state);
  renderResilience(resilience, state);
  renderCardioAge(cardiovascular_age, state);
  renderVo2Max(vo2_max, state.latestVo2Max, state);
}
