const TIME_ZONE = "America/Lima";

export function formatLimaClock(value: Date | string | number, includeSeconds = false) {
  const date = value instanceof Date ? value : new Date(value);
  const clock = new Intl.DateTimeFormat("en-GB", {
    timeZone: TIME_ZONE,
    hour: "2-digit",
    minute: "2-digit",
    ...(includeSeconds ? { second: "2-digit" as const } : {}),
    hourCycle: "h23",
  }).format(date);
  const period = new Intl.DateTimeFormat("en-US", {
    timeZone: TIME_ZONE,
    hour: "numeric",
    hour12: true,
  }).format(date).split(" ").at(-1)?.toUpperCase();

  return `${clock} ${period ?? ""}`.trim();
}

export function formatLimaDateTime(value: Date | string | number) {
  const date = value instanceof Date ? value : new Date(value);
  const calendarDate = new Intl.DateTimeFormat("es-PE", {
    timeZone: TIME_ZONE,
    day: "2-digit",
    month: "2-digit",
    year: "2-digit",
  }).format(date);

  return `${calendarDate}, ${formatLimaClock(date)}`;
}
