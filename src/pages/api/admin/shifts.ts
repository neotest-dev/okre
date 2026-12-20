import { getAdmin, isSameOrigin, json, readJson } from "../../../lib/admin";
import { SHIFT_WINDOW_ERROR, resolveShiftWindow } from "../../../lib/attendance";

export const prerender = false;
const UUID = /^[0-9a-f]{8}-[0-9a-f]{4}-[1-8][0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$/i;
const ISO_DATE = /^\d{4}-\d{2}-\d{2}$/;
const TIME = /^([01]\d|2[0-3]):[0-5]\d$/;
const validDate = (value: string) => ISO_DATE.test(value)
  && !Number.isNaN(Date.parse(`${value}T00:00:00Z`))
  && new Date(`${value}T00:00:00Z`).toISOString().slice(0, 10) === value;

export async function POST({ request, cookies }: { request: Request; cookies: import("astro").AstroCookies }) {
  if (!isSameOrigin(request)) return json({ error: "Solicitud no permitida." }, 403);
  const auth = await getAdmin(cookies, request);
  if (!auth) return json({ error: "No autorizado." }, 401);
  const body = await readJson(request);
  if (!body || typeof body.employee_id !== "string" || !UUID.test(body.employee_id)
    || typeof body.work_date !== "string" || !validDate(body.work_date)
    || typeof body.clock_in !== "string" || !TIME.test(body.clock_in)
    || (body.clock_out !== undefined && body.clock_out !== null
      && (typeof body.clock_out !== "string" || (body.clock_out !== "" && !TIME.test(body.clock_out))))
    || (body.note !== undefined && (typeof body.note !== "string" || body.note.length > 1000))) {
    return json({ error: "Revisa trabajador, fecha y horas. La entrada es obligatoria; la salida puede quedar pendiente." }, 400);
  }
  const clockOut = typeof body.clock_out === "string" && body.clock_out !== "" ? body.clock_out : null;
  if (!resolveShiftWindow(body.work_date, body.clock_in, clockOut)) {
    return json({ error: SHIFT_WINDOW_ERROR }, 400);
  }
  const { data, error } = await auth.db.rpc("admin_create_attendance", {
    p_actor: auth.user.id,
    p_employee_id: body.employee_id,
    p_work_date: body.work_date,
    p_clock_in: body.clock_in,
    p_clock_out: clockOut,
    p_note: body.note ?? null,
  });
  if (error) {
    if (error.message.includes("employee_not_found")) return json({ error: "No se encontró al trabajador." }, 404);
    if (error.message.includes("shift_before_hire")) return json({ error: "La fecha del turno es anterior a la incorporación del trabajador." }, 409);
    if (error.message.includes("attendance_one_open_shift_per_employee") || error.code === "23505") {
      return json({ error: "El trabajador ya tiene un turno en curso. Registra su salida antes de iniciar otro." }, 409);
    }
    if (error.message.includes("invalid_shift_window") || error.message.includes("invalid_shift")) return json({ error: SHIFT_WINDOW_ERROR }, 400);
    return json({ error: "No se pudo registrar el turno. Verifica la migración SQL." }, 400);
  }
  return json({ shift: data }, 201);
}
