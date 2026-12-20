import { getAdmin, isSameOrigin, json, limaMidnight, readJson } from "../../../lib/admin";
import { SHIFT_WINDOW_ERROR, hoursBetween, isCorrectionWindowValid, shiftWorkDate } from "../../../lib/attendance";

export const prerender = false;
const ISO_DATE = /^\d{4}-\d{2}-\d{2}$/;
const validDate = (value: string) => ISO_DATE.test(value)
  && !Number.isNaN(Date.parse(`${value}T00:00:00Z`))
  && new Date(`${value}T00:00:00Z`).toISOString().slice(0, 10) === value;
const validTimestamp = (value: unknown): value is string => typeof value === "string" && Number.isFinite(Date.parse(value));

export async function GET({ request, cookies }: { request: Request; cookies: import("astro").AstroCookies }) {
  const auth = await getAdmin(cookies, request);
  if (!auth) return json({ error: "No autorizado." }, 401);
  const params = new URL(request.url).searchParams;
  const from = params.get("from") ?? "";
  const to = params.get("to") ?? "";
  if (!validDate(from) || !validDate(to) || from > to
    || (Date.parse(`${to}T00:00:00Z`) - Date.parse(`${from}T00:00:00Z`)) > 30 * 86_400_000) {
    return json({ error: "Selecciona un rango válido de hasta 31 días." }, 400);
  }
  const fetchStart = limaMidnight(from);
  // Include shifts whose operational day is `to` but whose entry occurred after midnight.
  const fetchEnd = new Date(limaMidnight(to).getTime() + 86_400_000 + 2 * 3_600_000);
  const employeeId = params.get("employee_id");
  const role = params.get("role");
  let employeeQuery = auth.db.from("employees").select("id, full_name, role, active, hired_on, day_off_weekdays").order("full_name");
  if (role) employeeQuery = employeeQuery.eq("role", role);
  if (employeeId) employeeQuery = employeeQuery.eq("id", employeeId);
  const { data: employees, error: employeesError } = await employeeQuery;
  if (employeesError) return json({ error: "No se pudo cargar el personal." }, 503);
  const { data: settings, error: settingsError } = await auth.db.from("attendance_settings")
    .select("tracking_start").eq("id", true).maybeSingle();
  if (settingsError) return json({ error: "No se pudo cargar la configuración de asistencia. Verifica la migración SQL." }, 503);
  const trackingStart = settings?.tracking_start ?? null;
  const employeeIds = (employees ?? []).map((employee: any) => employee.id);
  if (!employeeIds.length) return json({ from, to, trackingStart, employees: [], shifts: [], payments: [], dayStatuses: [] });

  const { data: shifts, error } = await auth.db.from("attendance")
    .select("id, employee_id, clock_in, clock_out, source, employee:employees(id, full_name, role)")
    .gte("clock_in", fetchStart.toISOString())
    .lt("clock_in", fetchEnd.toISOString())
    .in("employee_id", employeeIds)
    .order("clock_in", { ascending: false });
  if (error) return json({ error: "No se pudieron cargar los registros. Verifica la migración SQL." }, 503);
  const now = Date.now();
  const rows = (shifts ?? []).flatMap((shift: any) => {
    const workDate = shiftWorkDate(shift.clock_in);
    if (workDate < from || workDate > to) return [];
    return [{ ...shift, work_date: workDate, hours: Number(hoursBetween(shift.clock_in, shift.clock_out, now).toFixed(2)) }];
  });

  let paymentQuery = auth.db.from("payment_status")
    .select("id, employee_id, period_start, period_end, status, paid_at, paid_shifts, note")
    .lte("period_start", to).gte("period_end", from);
  paymentQuery = paymentQuery.in("employee_id", employeeIds);
  const { data: payments } = await paymentQuery;
  const { data: dayStatuses, error: dayStatusError } = await auth.db.from("attendance_day_status")
    .select("employee_id, work_date, status, note")
    .gte("work_date", from).lte("work_date", to).in("employee_id", employeeIds);
  if (dayStatusError) return json({ error: "No se pudieron cargar las notas de faltas. Verifica la migración SQL." }, 503);
  return json({ from, to, trackingStart, employees: employees ?? [], shifts: rows, payments: payments ?? [], dayStatuses: dayStatuses ?? [] });
}

export async function POST({ request, cookies }: { request: Request; cookies: import("astro").AstroCookies }) {
  if (!isSameOrigin(request)) return json({ error: "Solicitud no permitida." }, 403);
  const auth = await getAdmin(cookies, request);
  if (!auth) return json({ error: "No autorizado." }, 401);
  const body = await readJson(request);
  if (!body || typeof body.id !== "string" || typeof body.reason !== "string"
    || body.reason.length > 1000
    || !validTimestamp(body.clock_in)
    || (body.clock_out !== null && !validTimestamp(body.clock_out))) {
    return json({ error: "Revisa los datos del turno." }, 400);
  }
  if (!isCorrectionWindowValid(body.clock_in, body.clock_out)) {
    return json({ error: SHIFT_WINDOW_ERROR }, 400);
  }
  const { error } = await auth.db.rpc("admin_correct_attendance", {
    p_actor: auth.user.id, p_attendance_id: body.id,
    p_clock_in: body.clock_in, p_clock_out: body.clock_out, p_reason: body.reason.trim(),
  });
  if (error) {
    if (error.message.includes("correction_reason_required")) {
      return json({ error: "Indica un motivo de corrección de al menos tres caracteres, salvo que solo registres la salida de un turno en curso." }, 400);
    }
    if (error.message.includes("attendance_one_open_shift_per_employee") || error.code === "23505") {
      return json({ error: "El trabajador ya tiene un turno en curso. Registra su salida antes de dejar otro turno abierto." }, 409);
    }
    if (error.message.includes("invalid_shift_window") || error.message.includes("invalid_times")) {
      return json({ error: SHIFT_WINDOW_ERROR }, 400);
    }
    return json({ error: "No se pudo corregir el turno. Verifica la migración SQL." }, 400);
  }
  return json({ ok: true });
}

export async function DELETE({ request, cookies }: { request: Request; cookies: import("astro").AstroCookies }) {
  if (!isSameOrigin(request)) return json({ error: "Solicitud no permitida." }, 403);
  const auth = await getAdmin(cookies, request);
  if (!auth) return json({ error: "No autorizado." }, 401);
  const body = await readJson(request);
  if (!body || typeof body.id !== "string" || !/^[0-9a-f]{8}-[0-9a-f]{4}-[1-8][0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$/i.test(body.id)
    || typeof body.reason !== "string" || body.reason.trim().length < 3 || body.reason.trim().length > 1000) {
    return json({ error: "Indica una marcación válida y un motivo de al menos tres caracteres." }, 400);
  }
  const { error } = await auth.db.rpc("admin_delete_attendance", {
    p_actor: auth.user.id, p_attendance_id: body.id, p_reason: body.reason.trim(),
  });
  if (error) return json({ error: "No se pudo borrar la marcación. Puede que ya haya sido eliminada." }, 400);
  return json({ ok: true });
}
