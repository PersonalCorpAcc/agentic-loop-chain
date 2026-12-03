// The smallest thing a chain of stages can be about: a duration written the way the loop's
// own soak values are written -- `5m`, `2h`, `1d` -- and a way back again. Enough for a change
// to be a real one-line edit on a real file, promoted through three branches.
const UNITS = { s: 1_000, m: 60_000, h: 3_600_000, d: 86_400_000, w: 604_800_000 };

// A year's worth of weeks, so anything longer is refused the same way an unreadable value is:
// a single mistyped unit should not turn into an years-long wait.
const MAX_MILLISECONDS = 52 * UNITS.w;

export function parse(value) {
  const match = /^([1-9]\d*)([smhdw])$/.exec(String(value ?? "").trim());
  if (match === null) return null;
  const milliseconds = Number(match[1]) * UNITS[match[2]];
  if (milliseconds > MAX_MILLISECONDS) return null;
  return milliseconds;
}

// The largest unit that divides the value exactly, so `format(parse(x))` gives back `x` for
// anything `parse` accepts.
export function format(milliseconds) {
  if (!Number.isInteger(milliseconds) || milliseconds <= 0) {
    throw new Error(`not a positive whole number of milliseconds: ${JSON.stringify(milliseconds)}`);
  }
  for (const [unit, size] of Object.entries(UNITS).reverse()) {
    if (milliseconds % size === 0) return `${milliseconds / size}${unit}`;
  }
  throw new Error(`not a whole number of seconds: ${milliseconds}`);
}
