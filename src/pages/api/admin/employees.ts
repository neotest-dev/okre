import { getAdmin, isSameOrigin, json, readJson, validText } from "../../../lib/admin";

export const prerender = false;
const ROLES = new Set(["Cocinero", "Ayudante de cocina", "Mesero", "Cajero", "Otros"]);

export async function GET({ cookies, request }: { cookies: import("astro").AstroCookies; request: Request }) {
  const auth = await getAdmin(cookies, request);
  if (!auth) return json({ error: "No autorizado." }, 401);
  const { data, error } = await auth.db.from("employees")
    .select("id, full_name, role, active, hired_on, created_at, updated_at")
    .order("active", { ascending: false }).order("full_name");
  return error ? json({ error: "No se pudo cargar el personal." }, 500) : json({ employees: data });
}

export async function POST({ request, cookies }: { request: Request; cookies: import("astro").AstroCookies }) {
  if (!isSameOrigin(request)) return json({ error: "Solicitud no permitida." }, 403);
  const auth = await getAdmin(cookies, request);
  if (!auth) return json({ error: "No autorizado." }, 401);
  const body = await readJson(request);
  if (!body || !validText(body.full_name, 120) || typeof body.role !== "string" || !ROLES.has(body.role)
    || !/^\d{6}$/.test(String(body.pin)) || !/^\d{4}-\d{2}-\d{2}$/.test(String(body.hired_on))) {
    return json({ error: "Revisa nombre, cargo, fecha y PIN de seis dígitos." }, 400);
  }
  const { data, error } = await auth.db.rpc("admin_create_employee", {
    p_actor: auth.user.id, p_full_name: String(body.full_name).trim(), p_role: body.role,
    p_hired_on: body.hired_on, p_pin: body.pin,
  });
  if (error) return json({ error: error.message.includes("pin_already_in_use") ? "Ese PIN ya está asignado." : "No se pudo crear el trabajador." }, 400);
  return json({ employee: { id: data.id, full_name: data.full_name, role: data.role, active: data.active, hired_on: data.hired_on } }, 201);
}
