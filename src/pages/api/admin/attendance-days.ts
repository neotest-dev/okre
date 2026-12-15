import { getAdmin, isSameOrigin, json, readJson } from "../../../lib/admin";

export const prerender = false;
const UUID = /^[0-9a-f]{8}-[0-9a-f]{4}-[1-8][0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$/i;
const ISO_DATE = /^\d{4}-\d{2}-\d{2}$/;
const STATUSES = new Set(["permission", "day_off", "absence"]);

export async function POST({ request, cookies }: { request: Request; cookies: import("astro").AstroCookies }) {
  if (!isSameOrigin(request)) return json({ error: "Solicitud no permitida." }, 403);
  const auth = await getAdmin(cookies, request);
  if (!auth) return json({ error: "No autorizado." }, 401);
  const body = await readJson(request);
  const status = body?.status === "" ? null : body?.status;
  if (!body || typeof body.employee_id !== "string" || !UUID.test(body.employee_id)
    || typeof body.work_date !== "string" || !ISO_DATE.test(body.work_date)
    || (status !== null && (typeof status !== "string" || !STATUSES.has(status)))
    || (body.note !== undefined && (typeof body.note !== "string" || body.note.length > 1000))) {
    return json({ error: "Revisa trabajador, fecha y clasificación." }, 400);
  }
  const { data, error } = await auth.db.rpc("admin_set_attendance_day_status", {
    p_actor: auth.user.id,
    p_employee_id: body.employee_id,
    p_work_date: body.work_date,
    p_status: status,
    p_note: body.note ?? null,
  });
  if (error) {
    if (error.message.includes("attendance_exists_for_day")) return json({ error: "Ya hay una marcación que coincide con ese día; no se puede clasificar como día sin registro." }, 409);
    if (error.message.includes("employee_not_found")) return json({ error: "No se encontró al trabajador." }, 404);
    return json({ error: "No se pudo guardar la clasificación. Verifica la migración SQL." }, 400);
  }
  return json({ result: data });
}
