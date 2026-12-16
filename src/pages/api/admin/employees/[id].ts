import { getAdmin, isSameOrigin, json, readJson, validText } from "../../../../lib/admin";

export const prerender = false;
const ROLES = new Set(["Cocinero", "Ayudante de cocina", "Mesero", "Cajero", "Otros"]);
const parseWeekdays = (value: unknown): number[] | null => {
  if (!Array.isArray(value)) return null;
  if (!value.every((day) => Number.isInteger(day) && Number(day) >= 0 && Number(day) <= 6)) return null;
  return [...new Set(value.map(Number))].sort((a, b) => a - b);
};

export async function PATCH({ request, cookies, params }: { request: Request; cookies: import("astro").AstroCookies; params: { id?: string } }) {
  if (!isSameOrigin(request)) return json({ error: "Solicitud no permitida." }, 403);
  const auth = await getAdmin(cookies, request);
  if (!auth) return json({ error: "No autorizado." }, 401);
  const body = await readJson(request);
  const dayOff = body?.day_off_weekdays === undefined ? undefined : parseWeekdays(body.day_off_weekdays);
  if (!body || !params.id || !validText(body.full_name, 120) || typeof body.role !== "string" || !ROLES.has(body.role)
    || typeof body.active !== "boolean" || !/^\d{4}-\d{2}-\d{2}$/.test(String(body.hired_on))
    || (body.pin !== undefined && body.pin !== "" && !/^\d{6}$/.test(String(body.pin))) || dayOff === null) {
    return json({ error: "Revisa los datos del trabajador, el PIN y el día de descanso." }, 400);
  }
  const { data, error } = await auth.db.rpc("admin_update_employee", {
    p_actor: auth.user.id, p_employee_id: params.id, p_full_name: String(body.full_name).trim(),
    p_role: body.role, p_active: body.active, p_hired_on: body.hired_on,
    p_new_pin: body.pin ? body.pin : null,
  });
  if (error) return json({ error: error.message.includes("pin_already_in_use") ? "Ese PIN ya está asignado." : "No se pudo actualizar el trabajador." }, 400);
  if (dayOff !== undefined) {
    const { error: dayOffError } = await auth.db.rpc("admin_set_employee_day_off", {
      p_actor: auth.user.id, p_employee_id: params.id, p_day_off_weekdays: dayOff,
    });
    if (dayOffError) return json({ error: "No se pudo guardar el día de descanso." }, 500);
  }
  return json({ employee: { id: data.id, full_name: data.full_name, role: data.role, active: data.active, hired_on: data.hired_on, day_off_weekdays: dayOff } });
}

export async function DELETE({ request, cookies, params }: { request: Request; cookies: import("astro").AstroCookies; params: { id?: string } }) {
  if (!isSameOrigin(request)) return json({ error: "Solicitud no permitida." }, 403);
  const auth = await getAdmin(cookies, request);
  if (!auth) return json({ error: "No autorizado." }, 401);
  const body = await readJson(request);
  if (!body || !params.id || !/^[0-9a-f]{8}-[0-9a-f]{4}-[1-8][0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$/i.test(params.id)
    || typeof body.reason !== "string" || body.reason.trim().length < 3 || body.reason.length > 1000) {
    return json({ error: "Indica un trabajador válido y un motivo de al menos tres caracteres." }, 400);
  }
  const { error } = await auth.db.rpc("admin_delete_employee", {
    p_actor: auth.user.id, p_employee_id: params.id, p_reason: body.reason.trim(),
  });
  if (error) {
    if (error.message.includes("employee_has_attendance")) return json({ error: "Este trabajador tiene marcaciones históricas y no se puede eliminar. Desactívalo para conservar su historial." }, 409);
    if (error.message.includes("employee_has_payments")) return json({ error: "Este trabajador tiene pagos registrados y no se puede eliminar. Desactívalo para conservar su historial." }, 409);
    if (error.message.includes("employee_not_found")) return json({ error: "El trabajador ya no existe." }, 404);
    return json({ error: "No se pudo eliminar el trabajador." }, 400);
  }
  return json({ ok: true });
}
