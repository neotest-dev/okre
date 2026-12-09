import { getAdmin, isSameOrigin, json, readJson } from "../../../lib/admin";

export const prerender = false;

export async function POST({ request, cookies }: { request: Request; cookies: import("astro").AstroCookies }) {
  if (!isSameOrigin(request)) return json({ error: "Solicitud no permitida." }, 403);
  const auth = await getAdmin(cookies, request);
  if (!auth) return json({ error: "No autorizado." }, 401);
  const body = await readJson(request);
  if (!body || typeof body.employee_id !== "string" || !/^\d{4}-\d{2}-\d{2}$/.test(String(body.period_start))
    || !/^\d{4}-\d{2}-\d{2}$/.test(String(body.period_end)) || !["paid", "pending"].includes(String(body.status))
    || (body.note !== undefined && (typeof body.note !== "string" || body.note.length > 1000))) {
    return json({ error: "Revisa trabajador, periodo y estado." }, 400);
  }
  const { data, error } = await auth.db.rpc("admin_upsert_payment", {
    p_actor: auth.user.id, p_employee_id: body.employee_id,
    p_period_start: body.period_start, p_period_end: body.period_end,
    p_status: body.status, p_note: body.note ?? null,
  });
  if (error) return json({ error: "No se pudo guardar el estado del periodo." }, 400);
  return json({ payment: data });
}
