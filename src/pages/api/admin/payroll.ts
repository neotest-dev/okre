import { getAdmin, isSameOrigin, json, limaDate, limaMidnight, readJson, validText } from "../../../lib/admin";

export const prerender = false;
const DATE = /^\d{4}-\d{2}-\d{2}$/;
const UUID = /^[0-9a-f]{8}-[0-9a-f]{4}-[1-8][0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$/i;
const ROLES = new Set(["Cocinero", "Ayudante de cocina", "Cajero", "Mesero", "Otros"]);
const SHIFTS = new Set(["morning", "night", "both"]);
const PERIOD_SHIFTS = new Set(["morning", "night", "all"]);
const PAY_MODES = new Set(["turn", "daily", "fixed", "hourly"]);
const DAY_STATUSES = new Set(["worked", "absence", "rest", "non_working"]);
const validDate = (value: unknown): value is string => typeof value === "string" && DATE.test(value)
  && !Number.isNaN(Date.parse(`${value}T00:00:00Z`))
  && new Date(`${value}T00:00:00Z`).toISOString().slice(0, 10) === value;

export async function GET({ request, cookies }: { request: Request; cookies: import("astro").AstroCookies }) {
  const auth = await getAdmin(cookies, request);
  if (!auth) return json({ error: "No autorizado." }, 401);
  const params = new URL(request.url).searchParams;
  if (params.get("history") === "1") {
    const [closures, transactions] = await Promise.all([
      auth.db.from("payroll_period_closures").select("period_start,period_end,snapshot,closed_at").order("period_start", { ascending: false }),
      auth.db.from("payroll_transactions").select("id,employee_id,period_start,period_end,occurred_on,kind,amount,note").order("occurred_on", { ascending: false }).limit(1000),
    ]);
    if (closures.error || transactions.error) return json({ error: "No se pudo cargar el historial de planillas." }, 503);
    return json({ closures: closures.data ?? [], transactions: transactions.data ?? [] });
  }
  const from = params.get("from") ?? "";
  const to = params.get("to") ?? "";
  if (!validDate(from) || !validDate(to) || from > to
    || Date.parse(`${to}T00:00:00Z`) - Date.parse(`${from}T00:00:00Z`) > 40 * 86_400_000) {
    return json({ error: "Selecciona un periodo válido de hasta 41 días." }, 400);
  }
  const { data: employees, error: employeeError } = await auth.db.from("employees")
     .select("id,full_name,role,employment_type,active,hired_on,day_off_weekdays,work_shift,pay_mode,monthly_salary,daily_rate,mesero_weekly_goal")
    .order("active", { ascending: false }).order("full_name");
  if (employeeError) return json({ error: "No se pudo cargar el personal. Aplica la migración de Planillas y pagos." }, 503);
  const { data: weeklySchedule, error: scheduleError } = await auth.db.from("payroll_weekly_schedule")
    .select("effective_from,weekday,morning_open,night_open").order("effective_from").order("weekday");
  if (scheduleError) return json({ error: "No se pudo cargar el horario semanal. Aplica la migración de Planillas." }, 503);
  const ids = (employees ?? []).map((employee: any) => employee.id);
  if (!ids.length) return json({ from, to, employees: [], shifts: [], dayEntries: [], transactions: [], holidays: [], closures: [], weeklySchedule: weeklySchedule ?? [] });
  // Include adjacent dates so mesero weekly-hour summaries remain complete at
  // the 14th/13th payroll boundaries; the UI filters payable hours by period.
  const start = new Date(limaMidnight(from).getTime() - 7 * 86_400_000);
  const end = new Date(limaMidnight(to).getTime() + 8 * 86_400_000);
  const [attendance, dayEntries, transactions, holidays, closures] = await Promise.all([
    auth.db.from("attendance").select("id,employee_id,clock_in,clock_out,source")
      .gte("clock_in", start.toISOString()).lt("clock_in", end.toISOString()).in("employee_id", ids).order("clock_in"),
    auth.db.from("payroll_day_entries").select("id,employee_id,work_date,shift,status,reason")
      .gte("work_date", from).lte("work_date", to).in("employee_id", ids),
    auth.db.from("payroll_transactions").select("id,employee_id,period_start,period_end,occurred_on,kind,amount,note")
      .gte("period_start", from).lte("period_start", to).in("employee_id", ids).order("occurred_on", { ascending: false }),
    auth.db.from("payroll_holidays").select("id,holiday_date,shift,name").gte("holiday_date", from).lte("holiday_date", to).order("holiday_date"),
    auth.db.from("payroll_period_closures").select("period_start,period_end,snapshot,closed_at")
      .gte("period_start", from).lte("period_start", to).order("period_start", { ascending: false }),
  ]);
  const failed = [attendance, dayEntries, transactions, holidays, closures].find((result) => result.error);
  if (failed?.error) return json({ error: "No se pudieron cargar los datos de planilla. Verifica la migración." }, 503);
  const shifts = (attendance.data ?? []).map((row: any) => ({
    ...row,
    work_date: new Intl.DateTimeFormat("en-CA", { timeZone: "America/Lima", year: "numeric", month: "2-digit", day: "2-digit" }).format(new Date(row.clock_in)),
    hours: row.clock_out ? Math.max(0, (Date.parse(row.clock_out) - Date.parse(row.clock_in)) / 3_600_000) : 0,
  }));
  return json({ from, to, employees, shifts, dayEntries: dayEntries.data ?? [], transactions: transactions.data ?? [], holidays: holidays.data ?? [], closures: closures.data ?? [], weeklySchedule: weeklySchedule ?? [] });
}

export async function POST({ request, cookies }: { request: Request; cookies: import("astro").AstroCookies }) {
  if (!isSameOrigin(request)) return json({ error: "Solicitud no permitida." }, 403);
  const auth = await getAdmin(cookies, request);
  if (!auth) return json({ error: "No autorizado." }, 401);
  const body = await readJson(request);
  if (!body || typeof body.action !== "string") return json({ error: "Solicitud inválida." }, 400);
  const actor = auth.user.id;
  let rpc = "";
  let args: Record<string, unknown> = {};

  if (body.action === "employee") {
    const id = body.id === null || body.id === undefined || body.id === "" ? null : body.id;
    const weekdays = body.day_off_weekdays;
    if ((id !== null && (typeof id !== "string" || !UUID.test(id)))
      || !validText(body.full_name, 120) || typeof body.role !== "string" || !ROLES.has(body.role)
       || !validDate(body.hired_on) || typeof body.active !== "boolean"
       || !["fixed", "occasional"].includes(String(body.employment_type))
      || typeof body.work_shift !== "string" || !SHIFTS.has(body.work_shift)
      || typeof body.pay_mode !== "string" || !PAY_MODES.has(body.pay_mode)
       || typeof body.monthly_salary !== "number" || !Number.isFinite(body.monthly_salary) || body.monthly_salary < 0
       || typeof body.daily_rate !== "number" || !Number.isFinite(body.daily_rate) || body.daily_rate < 0
       || (body.pay_mode === "daily" && body.daily_rate <= 0)
      || typeof body.mesero_weekly_goal !== "boolean" || !Array.isArray(weekdays)
      || !weekdays.every((day) => Number.isInteger(day) && Number(day) >= 0 && Number(day) <= 6)
       || (body.role === "Cocinero" && (body.employment_type !== "fixed" || body.pay_mode !== "fixed"))
       || ((body.role === "Mesero" || (body.role === "Ayudante de cocina" && body.employment_type === "occasional")) && body.pay_mode !== "hourly")
       || (!(body.role === "Mesero" || (body.role === "Ayudante de cocina" && body.employment_type === "occasional") || body.role === "Cocinero")
          && !["turn", "daily", "fixed"].includes(String(body.pay_mode)))) {
      return json({ error: "Revisa los datos del trabajador y su modalidad de pago." }, 400);
    }
    rpc = "admin_payroll_save_employee";
     args = { p_actor: actor, p_employee_id: id, p_full_name: body.full_name.trim(), p_role: body.role, p_employment_type: body.employment_type,
      p_hired_on: body.hired_on, p_active: body.active, p_work_shift: body.work_shift, p_pay_mode: body.pay_mode,
       p_monthly_salary: body.monthly_salary, p_daily_rate: body.daily_rate, p_mesero_weekly_goal: body.mesero_weekly_goal,
      p_day_off_weekdays: [...new Set(weekdays.map(Number))] };
  } else if (body.action === "day") {
    if (typeof body.employee_id !== "string" || !UUID.test(body.employee_id) || !validDate(body.work_date)
      || typeof body.shift !== "string" || !PERIOD_SHIFTS.has(body.shift)
      || typeof body.status !== "string" || !DAY_STATUSES.has(body.status)
      || (body.status === "rest" && body.shift !== "all")
      || (body.reason !== undefined && (typeof body.reason !== "string" || body.reason.length > 1000))) return json({ error: "Indica fecha, turno y estado del día." }, 400);
    rpc = "admin_payroll_set_day";
    args = { p_actor: actor, p_employee_id: body.employee_id, p_work_date: body.work_date, p_shift: body.shift,
      p_status: body.status, p_reason: typeof body.reason === "string" ? body.reason.trim() : null };
  } else if (body.action === "transaction") {
    if (typeof body.employee_id !== "string" || !UUID.test(body.employee_id) || !validDate(body.period_start)
      || !validDate(body.period_end) || !validDate(body.occurred_on) || body.period_start > body.period_end
      || body.occurred_on < body.period_start || body.occurred_on > body.period_end
      || !["payment", "advance"].includes(String(body.kind)) || typeof body.amount !== "number"
      || !Number.isFinite(body.amount) || body.amount <= 0 || (body.note !== undefined && (typeof body.note !== "string" || body.note.length > 1000))) {
      return json({ error: "Revisa trabajador, fechas, tipo y monto del movimiento." }, 400);
    }
    rpc = "admin_payroll_add_transaction";
    args = { p_actor: actor, p_employee_id: body.employee_id, p_period_start: body.period_start,
      p_period_end: body.period_end, p_occurred_on: body.occurred_on, p_kind: body.kind,
      p_amount: body.amount, p_note: body.note ?? null };
  } else if (body.action === "holiday") {
    if (!validDate(body.holiday_date) || typeof body.shift !== "string" || !PERIOD_SHIFTS.has(body.shift)
      || !validText(body.name, 120)) return json({ error: "Revisa fecha, turno y nombre del feriado." }, 400);
    rpc = "admin_payroll_save_holiday";
    args = { p_actor: actor, p_holiday_date: body.holiday_date, p_shift: body.shift, p_name: body.name.trim() };
  } else if (body.action === "schedule") {
    const schedule = body.schedule;
    if (!Array.isArray(schedule) || schedule.length !== 7
      || !schedule.every((row) => row && Number.isInteger(row.weekday) && row.weekday >= 0 && row.weekday <= 6
        && typeof row.morning_open === "boolean" && typeof row.night_open === "boolean")
      || new Set(schedule.map((row) => row.weekday)).size !== 7) {
      return json({ error: "Configura mañana y noche para los siete días de la semana." }, 400);
    }
    rpc = "admin_payroll_save_weekly_schedule";
    args = { p_actor: actor, p_effective_from: limaDate(), p_schedule: schedule };
  } else if (body.action === "mesero_shift") {
    const id = body.id === null || body.id === undefined || body.id === "" ? null : body.id;
    if ((id !== null && (typeof id !== "string" || !UUID.test(id))) || typeof body.employee_id !== "string" || !UUID.test(body.employee_id)
      || typeof body.shift !== "string" || !["morning", "night"].includes(body.shift)
      || !validDate(body.work_date) || typeof body.clock_in !== "string" || !/^\d{2}:\d{2}$/.test(body.clock_in)
      || typeof body.clock_out !== "string" || !/^\d{2}:\d{2}$/.test(body.clock_out)) {
      return json({ error: "Indica trabajador, fecha, entrada y salida." }, 400);
    }
    rpc = "admin_payroll_save_mesero_shift";
    args = { p_actor: actor, p_employee_id: body.employee_id, p_attendance_id: id, p_work_date: body.work_date, p_shift: body.shift,
      p_clock_in: body.clock_in, p_clock_out: body.clock_out };
  } else if (body.action === "delete") {
    if (typeof body.table !== "string" || !["payroll_transaction", "payroll_holiday"].includes(body.table)
      || typeof body.id !== "string" || !UUID.test(body.id) || !validText(body.reason, 1000)) {
      return json({ error: "Indica el registro y el motivo del borrado." }, 400);
    }
    rpc = "admin_payroll_delete_row";
    args = { p_actor: actor, p_table: body.table, p_row_id: body.id, p_reason: body.reason.trim() };
  } else if (body.action === "close") {
    if (!validDate(body.period_start) || !validDate(body.period_end) || body.period_start > body.period_end
      || body.snapshot === null || typeof body.snapshot !== "object") return json({ error: "Periodo o detalle inválido." }, 400);
    rpc = "admin_payroll_close_period";
    args = { p_actor: actor, p_period_start: body.period_start, p_period_end: body.period_end, p_snapshot: body.snapshot };
  } else return json({ error: "Operación no reconocida." }, 400);

  const { data, error } = await auth.db.rpc(rpc, args);
  if (error) return json({ error: "No se pudo guardar el cambio. Verifica la migración de Planillas y pagos." }, 400);
  return json({ ok: true, data });
}
