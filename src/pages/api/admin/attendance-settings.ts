import { getAdmin, isSameOrigin, json, readJson } from "../../../lib/admin";

export const prerender = false;
const ISO_DATE = /^\d{4}-\d{2}-\d{2}$/;
const validDate = (value: string) => ISO_DATE.test(value)
  && !Number.isNaN(Date.parse(`${value}T00:00:00Z`))
  && new Date(`${value}T00:00:00Z`).toISOString().slice(0, 10) === value;

export async function PATCH({ request, cookies }: { request: Request; cookies: import("astro").AstroCookies }) {
  if (!isSameOrigin(request)) return json({ error: "Solicitud no permitida." }, 403);
  const auth = await getAdmin(cookies, request);
  if (!auth) return json({ error: "No autorizado." }, 401);
  const body = await readJson(request);
  const start = body?.tracking_start === null || body?.tracking_start === "" ? null : body?.tracking_start;
  if (!body || (start !== null && (typeof start !== "string" || !validDate(start)))) {
    return json({ error: "Indica una fecha válida para el control de asistencia." }, 400);
  }
  const { data, error } = await auth.db.rpc("admin_set_attendance_tracking_start", {
    p_actor: auth.user.id, p_start: start,
  });
  if (error) return json({ error: "No se pudo guardar la fecha de control. Verifica la migración SQL." }, 400);
  return json({ ok: true, tracking_start: data.tracking_start });
}
