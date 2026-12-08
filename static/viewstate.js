// The view kept in the URL hash, so a reload or a shared link shows the same
// thing: the range (a preset or two dates) and the night picked on the sleep
// stage chart. Free of DOM so `node --test` can run it.
import { rangeDays } from "./charts/days.js";

export const PRESET_DAYS = [7, 14, 30, 90, 180];
export const DEFAULT_DAYS = 30;
// The charts load every sleep period in a hand-picked range with its 5-minute
// series, so it is capped; the Monthly Averages chart covers longer spans.
export const MAX_CUSTOM_DAYS = 366;

const isDay = (s) => /^\d{4}-\d{2}-\d{2}$/.test(s ?? "")
  && new Date(`${s}T00:00:00Z`).toJSON()?.slice(0, 10) === s;

function customRange(start, end) {
  if (!isDay(start) || !isDay(end) || start > end) return null;
  return rangeDays(start, end).length > MAX_CUSTOM_DAYS ? null : { start, end };
}

// The view a hash like "#days=90&night=2026-12-01" describes.
// Anything missing or unusable falls back to the default view.
export function parseViewState(hash) {
  const q = new URLSearchParams(hash.replace(/^#/, ""));
  const days = Number(q.get("days"));
  const night = q.get("night");
  return {
    days: PRESET_DAYS.includes(days) ? days : DEFAULT_DAYS,
    customRange: customRange(q.get("start"), q.get("end")),
    sleepDay: isDay(night) ? night : null,
  };
}

// The hash for a view, "" for the default one. The latest night is left out,
// so that a reload moves on to a newer one.
export function formatViewState({ days, customRange: range, sleepDay }, latestNight) {
  const q = new URLSearchParams();
  if (range) {
    q.set("start", range.start);
    q.set("end", range.end);
  } else if (days !== DEFAULT_DAYS) {
    q.set("days", days);
  }
  if (sleepDay && sleepDay !== latestNight) q.set("night", sleepDay);
  const text = q.toString();
  return text ? `#${text}` : "";
}
