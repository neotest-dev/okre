export const SHIFT_WINDOW_ERROR = "El turno debe quedar entre las 07:00 y la 01:00 del día siguiente; si indicas salida, debe ser posterior a la entrada.";
export const SHIFT_WINDOW_HINT = "La entrada puede ser desde las 07:00; la salida es opcional mientras el turno sigue en curso. Si la indicas, puede pasar de medianoche hasta la 01:00 del día siguiente; usa 00:00–01:00 para horas después de medianoche.";

const TIME = /^([01]\d|2[0-3]):([0-5]\d)$/;
const ISO_DATE = /^\d{4}-\d{2}-\d{2}$/;
const WINDOW_START = 7 * 60;
const WINDOW_END = 25 * 60;
const DAY_MINUTES = 24 * 60;

function validDate(value: string) {
  return ISO_DATE.test(value)
    && !Number.isNaN(Date.parse(`${value}T00:00:00Z`))
    && new Date(`${value}T00:00:00Z`).toISOString().slice(0, 10) === value;
}

export function addLimaDays(date: string, days: number) {
  const cursor = new Date(`${date}T00:00:00Z`);
  cursor.setUTCDate(cursor.getUTCDate() + days);
  return cursor.toISOString().slice(0, 10);
}

function timeToWindowMinutes(value: string) {
  const match = TIME.exec(value);
  if (!match) return null;
  const minutes = Number(match[1]) * 60 + Number(match[2]);
  return minutes < WINDOW_START ? minutes + DAY_MINUTES : minutes;
}

function windowMinutesToDate(workDate: string, minutes: number) {
  const dayOffset = minutes >= DAY_MINUTES ? 1 : 0;
  const minuteOfDay = minutes % DAY_MINUTES;
  const hours = String(Math.floor(minuteOfDay / 60)).padStart(2, "0");
  const mins = String(minuteOfDay % 60).padStart(2, "0");
  return new Date(`${addLimaDays(workDate, dayOffset)}T${hours}:${mins}:00-05:00`);
}

export function resolveShiftWindow(workDate: string, clockIn: string, clockOut?: string | null) {
  if (!validDate(workDate)) return null;
  const inMinutes = timeToWindowMinutes(clockIn);
  if (inMinutes === null || inMinutes < WINDOW_START || inMinutes >= WINDOW_END) return null;
  const start = windowMinutesToDate(workDate, inMinutes);
  if (Number.isNaN(start.getTime())) return null;
  if (!clockOut) return { clockIn: start, clockOut: null };
  const outMinutes = timeToWindowMinutes(clockOut);
  if (outMinutes === null || outMinutes <= inMinutes || outMinutes > WINDOW_END) return null;
  const end = windowMinutesToDate(workDate, outMinutes);
  if (Number.isNaN(end.getTime())) return null;
  return { clockIn: start, clockOut: end };
}

export function shiftWorkDate(clockIn: string | Date) {
  const date = clockIn instanceof Date ? clockIn : new Date(clockIn);
  const parts = new Intl.DateTimeFormat("en-CA", {
    timeZone: "America/Lima", year: "numeric", month: "2-digit", day: "2-digit",
    hour: "2-digit", hourCycle: "h23",
  }).formatToParts(date);
  const get = (type: string) => parts.find((part) => part.type === type)?.value ?? "";
  const localDate = `${get("year")}-${get("month")}-${get("day")}`;
  return get("hour") === "00" ? addLimaDays(localDate, -1) : localDate;
}

export function isCorrectionWindowValid(clockIn: string, clockOut: string | null) {
  const startMs = new Date(clockIn).getTime();
  if (!Number.isFinite(startMs)) return false;
  const workDate = shiftWorkDate(clockIn);
  const windowStart = new Date(`${workDate}T07:00:00-05:00`).getTime();
  const windowEnd = new Date(`${addLimaDays(workDate, 1)}T01:00:00-05:00`).getTime();
  if (startMs < windowStart || startMs >= windowEnd) return false;
  if (clockOut === null) return true;
  const endMs = new Date(clockOut).getTime();
  return Number.isFinite(endMs) && endMs > startMs && endMs <= windowEnd;
}

function openShiftWindowEnd(clockIn: string) {
  return new Date(`${addLimaDays(shiftWorkDate(clockIn), 1)}T01:00:00-05:00`).getTime();
}

export function hoursBetween(clockIn: string, clockOut: string | null, now = Date.now()) {
  const start = new Date(clockIn).getTime();
  const end = clockOut ? new Date(clockOut).getTime() : Math.min(now, openShiftWindowEnd(clockIn));
  if (!Number.isFinite(start) || !Number.isFinite(end)) return 0;
  return Math.max(0, (end - start) / 3_600_000);
}

export function overlapHours(clockIn: string, clockOut: string | null, from: number, to: number, now = Date.now()) {
  const start = Math.max(new Date(clockIn).getTime(), from);
  const end = Math.min(clockOut ? new Date(clockOut).getTime() : Math.min(now, openShiftWindowEnd(clockIn)), to, now);
  if (!Number.isFinite(start) || !Number.isFinite(end)) return 0;
  return Math.max(0, (end - start) / 3_600_000);
}
