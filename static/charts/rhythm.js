// The daily activity rhythm out of Oura's class_5_min string: one character
// per five minutes from the record's timestamp (04:00 local). Free of DOM and
// Chart.js so `node --test` can run it.

export const BIN_MINUTES = 30;
export const BINS_PER_DAY = (24 * 60) / BIN_MINUTES;
// The columns start where Oura's day does.
export const DAY_START_MINUTES = 4 * 60;

// This much non-wear and the day's activity score may only say the ring was
// off. Charging takes an hour or so most days, which is not worth a note.
export const NON_WEAR_NOTE_SECONDS = 4 * 3600;

export const longNonWear = (record) => (record?.non_wear_time ?? 0) >= NON_WEAR_NOTE_SECONDS;

// class_5_min codes: 0 non-wear, 1 rest, 2 inactive, 3 low, 4 medium, 5 high.
const LEVEL_OF_CODE = ["nonwear", "rest", "sedentary", "light", "hard", "hard"];
// Least to most notable, for breaking ties.
const LEVELS = ["nonwear", "rest", "sedentary", "light", "hard"];

// Ten minutes of medium or high activity mark the half hour, or a short
// exercise would vanish into the sitting around it.
const HARD_SLOTS = 2;

function binLevel(levels) {
  const count = (level) => levels.filter((l) => l === level).length;
  if (count("hard") >= HARD_SLOTS) return "hard";
  return LEVELS.reduce((best, l) => (count(l) >= count(best) ? l : best));
}

// The record's BINS_PER_DAY half hours, each a level or null where the string
// does not reach (today).
export function rhythmBins(record) {
  const slots = Array.from({ length: BINS_PER_DAY }, () => []);
  const time = /T(\d{2}):(\d{2})/.exec(record?.timestamp ?? "");
  const start = time ? Number(time[1]) * 60 + Number(time[2]) : DAY_START_MINUTES;
  [...(record?.class_5_min ?? "")].forEach((code, i) => {
    const minute = (start - DAY_START_MINUTES + i * 5 + 24 * 60) % (24 * 60);
    const level = LEVEL_OF_CODE[code];
    if (level) slots[Math.floor(minute / BIN_MINUTES)].push(level);
  });
  return slots.map((levels) => (levels.length ? binLevel(levels) : null));
}

// "07:30" for the column `bin`.
export function binClock(bin) {
  const minutes = (DAY_START_MINUTES + bin * BIN_MINUTES) % (24 * 60);
  return `${String(Math.floor(minutes / 60)).padStart(2, "0")}:${String(minutes % 60).padStart(2, "0")}`;
}
