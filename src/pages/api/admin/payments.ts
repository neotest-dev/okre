import { getAdmin, isSameOrigin, json, readJson } from "../../../lib/admin";

export const prerender = false;

export async function POST({ request, cookies }: { request: Request; cookies: import("astro").AstroCookies }) {
  if (!isSameOrigin(request)) return json({ error: "Solicitud no permitida." }, 403);
  const auth = await getAdmin(cookies, request);
  if (!auth) return json({ error: "No autorizado." }, 401);
  const body = await readJson(request);
  if (!body || typeof body.employee_id !== "string" || !/^[0-9a-f]{8}-[0-9a-f]{4}-[1-8][0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$/i.test(body.employee_id)
    || !/^\d{4}-\d{2}-\d{2}$/.test(String(body.period_start)) || !/^\d{4}-\d{2}-\d{2}$/.test(String(body.period_end))
    || typeof body.paid_shifts !== "number" || !Number.isInteger(body.paid_shifts) || body.paid_shifts < 0
    || (body.note !== undefined && (typeof body.note !== "string" || body.note.length > 1000))) {
    return json({ error: "Revisa trabajador, periodo y cantidad de turnos pagados." }, 400);
  }
  const { data, error } = await auth.db.rpc("admin_set_paid_shifts", {
    p_actor: auth.user.id, p_employee_id: body.employee_id,
    p_period_start: body.period_start, p_period_end: body.period_end,
    p_paid_shifts: body.paid_shifts, p_note: body.note ?? null,
  });
  if (error) return json({ error: error.message.includes("paid_shift_count_exceeds_total")
    ? "La cantidad de turnos pagados no puede superar los turnos registrados en este periodo."
    : "No se pudo guardar el avance del pago. Verifica que aplicaste la migración de pagos parciales." }, 400);
  return json({ payment: data });
}
