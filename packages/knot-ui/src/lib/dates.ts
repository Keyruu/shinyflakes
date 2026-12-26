// Dates use the platform's Intl formatters: relative text for scanning,
// the absolute local time as a tooltip.

const relative = new Intl.RelativeTimeFormat(undefined, { numeric: "auto" });
const absolute = new Intl.DateTimeFormat(undefined, { dateStyle: "medium", timeStyle: "short" });

const steps: [Intl.RelativeTimeFormatUnit, number][] = [
  ["second", 60],
  ["minute", 60],
  ["hour", 24],
  ["day", 7],
  ["week", 4.345],
  ["month", 12],
  ["year", Infinity],
];

const parse = (value: unknown): Date | null => {
  if (!value) return null;
  const date = new Date(String(value));
  return Number.isNaN(date.getTime()) ? null : date;
};

export function ago(value: unknown, now = Date.now()): string {
  const date = parse(value);
  if (!date) return "";
  let delta = (date.getTime() - now) / 1000;
  for (const [unit, size] of steps) {
    if (Math.abs(delta) < size) return relative.format(Math.round(delta), unit);
    delta /= size;
  }
  return "";
}

export function exact(value: unknown): string {
  const date = parse(value);
  return date ? absolute.format(date) : "";
}
