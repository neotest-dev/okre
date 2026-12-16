import { getAdmin, isSameOrigin, json, limaMidnight, readJson } from "../../../lib/admin";

export const prerender = false;
const ISO_DATE = /^\d{4}-\d{2}-\d{2}$/;
const validDate = (value: string) => ISO_DATE.test(value)
  && !Number.isNaN(Date.parse(`${value}T00:00:00Z`))
  && new Date(`${value}T00:00:00Z`).toISOString().slice(0, 10) === value;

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
  const { error: missedError } = await auth.db.rpc("mark_missed_attendance");
  if (missedError) return json({ error: "No se pudieron actualizar turnos vencidos. Verifica la migración de marcaciones automáticas." }, 503);
  const start = limaMidnight(from);
  const end = new Date(limaMidnight(to).getTime() + 86_400_000);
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
    .lt("clock_in", end.toISOString())
    .or(`clock_out.is.null,clock_out.gt.${start.toISOString()}`)
    .in("employee_id", employeeIds)
    .order("clock_in", { ascending: false });
  if (error) return json({ error: "No se pudieron cargar los registros. Verifica la migración SQL." }, 503);

  let paymentQuery = auth.db.from("payment_status")
    .select("id, employee_id, period_start, period_end, status, paid_at, paid_shifts, note")
    .lte("period_start", to).gte("period_end", from);
  paymentQuery = paymentQuery.in("employee_id", employeeIds);
  const { data: payments } = await paymentQuery;
  const { data: dayStatuses, error: dayStatusError } = await auth.db.from("attendance_day_status")
    .select("employee_id, work_date, status, note")
    .gte("work_date", from).lte("work_date", to).in("employee_id", employeeIds);
  if (dayStatusError) return json({ error: "No se pudieron cargar las clasificaciones de días. Verifica la migración SQL." }, 503);
  const rangeMs = { from: start.getTime(), to: end.getTime(), now: Date.now() };
  const rows = (shifts ?? []).map((s: any) => {
    const fromMs = Math.max(new Date(s.clock_in).getTime(), rangeMs.from);
    const toMs = Math.min(s.clock_out ? new Date(s.clock_out).getTime() : rangeMs.now, rangeMs.to, rangeMs.now);
    return { ...s, hours: Number((Math.max(0, toMs - fromMs) / 3_600_000).toFixed(2)) };
  });
  return json({ from, to, trackingStart, employees: employees ?? [], shifts: rows, payments: payments ?? [], dayStatuses: dayStatuses ?? [] });
}

export async function POST({ request, cookies }: { request: Request; cookies: import("astro").AstroCookies }) {
  if (!isSameOrigin(request)) return json({ error: "Solicitud no permitida." }, 403);
  const auth = await getAdmin(cookies, request);
  if (!auth) return json({ error: "No autorizado." }, 401);
  const body = await readJson(request);
  if (!body || typeof body.id !== "string" || typeof body.reason !== "string" || body.reason.trim().length < 3
    || typeof body.clock_in !== "string" || (body.clock_out !== null && typeof body.clock_out !== "string")) {
    return json({ error: "Indica entrada, salida y motivo de la corrección." }, 400);
  }
  const { error } = await auth.db.rpc("admin_correct_attendance", {
    p_actor: auth.user.id, p_attendance_id: body.id,
    p_clock_in: body.clock_in, p_clock_out: body.clock_out, p_reason: body.reason.trim(),
  });
  if (error) return json({ error: "No se pudo corregir el turno. Revisa que la salida sea posterior a la entrada." }, 400);
  return json({ ok: true });
}

export async function DELETE({ request, cookies }: { request: Request; cookies: import("astro").AstroCookies }) {
  if (!isSameOrigin(request)) return json({ error: "Solicitud no permitida." }, 403);
  const auth = await getAdmin(cookies, request);
  if (!auth) return json({ error: "No autorizado." }, 401);
  const body = await readJson(request);
  if (!body || typeof body.id !== "string" || !/^[0-9a-f]{8}-[0-9a-f]{4}-[1-8][0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$/i.test(body.id)
    || typeof body.reason !== "string" || body.reason.trim().length < 3 || body.reason.length > 1000) {
    return json({ error: "Indica una marcación válida y un motivo de al menos tres caracteres." }, 400);
  }
  const { error } = await auth.db.rpc("admin_delete_attendance", {
    p_actor: auth.user.id, p_attendance_id: body.id, p_reason: body.reason.trim(),
  });
  if (error) return json({ error: "No se pudo borrar la marcación. Puede que ya haya sido eliminada." }, 400);
  return json({ ok: true });
}
