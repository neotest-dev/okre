import { getAdmin, isSameOrigin, json, readJson, validText } from "../../../lib/admin";

export const prerender = false;
const isUuid = (value: unknown) => typeof value === "string" && /^[0-9a-f]{8}-[0-9a-f]{4}-[1-8][0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$/i.test(value);

export async function GET({ cookies, request }: { cookies: import("astro").AstroCookies; request: Request }) {
  const auth = await getAdmin(cookies, request);
  if (!auth) return json({ error: "No autorizado." }, 401);
  const { data, error } = await auth.db.rpc("admin_list_employee_roles", { p_actor: auth.user.id });
  if (error) return json({ error: "No se pudieron cargar los cargos. Aplica la migración de cargos." }, 503);
  return json({ roles: data ?? [] });
}

export async function POST({ cookies, request }: { cookies: import("astro").AstroCookies; request: Request }) {
  if (!isSameOrigin(request)) return json({ error: "Solicitud no permitida." }, 403);
  const auth = await getAdmin(cookies, request);
  if (!auth) return json({ error: "No autorizado." }, 401);
  const body = await readJson(request);
  if (!body || !["create", "rename", "active"].includes(String(body.action))) return json({ error: "Acción de cargo inválida." }, 400);
  const action = String(body.action);
  const name = body.name === undefined ? null : validText(body.name, 80) && body.name.trim().length >= 2 ? body.name.trim() : null;
  const roleId = body.role_id === undefined ? null : body.role_id;
  const active = body.active === undefined ? null : body.active;
  if ((action === "create" || action === "rename") && !name) return json({ error: "Escribe un cargo de al menos dos caracteres." }, 400);
  if ((action === "rename" || action === "active") && !isUuid(roleId)) return json({ error: "Cargo inválido." }, 400);
  if (action === "active" && typeof active !== "boolean") return json({ error: "Estado de cargo inválido." }, 400);
  const { data, error } = await auth.db.rpc("admin_manage_employee_role", {
    p_actor: auth.user.id, p_action: action, p_role_id: roleId, p_name: name, p_active: active,
  });
  if (error) {
    if (error.message.includes("employee_role_in_use")) return json({ error: "Primero cambia de cargo a los trabajadores que todavía lo usan." }, 409);
    if (error.code === "23505") return json({ error: "Ya existe un cargo con ese nombre." }, 409);
    if (error.message.includes("employee_role_not_found")) return json({ error: "Ese cargo ya no existe." }, 404);
    return json({ error: "No se pudo guardar el cargo." }, 400);
  }
  return json({ role: data });
}
