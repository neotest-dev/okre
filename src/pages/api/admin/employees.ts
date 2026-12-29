import { getAdmin, isSameOrigin, json, readJson, validText } from "../../../lib/admin";

export const prerender = false;
const parseWeekdays = (value: unknown): number[] | null => {
  if (!Array.isArray(value)) return null;
  if (!value.every((day) => Number.isInteger(day) && Number(day) >= 0 && Number(day) <= 6)) return null;
  return [...new Set(value.map(Number))].sort((a, b) => a - b);
};

export async function GET({ cookies, request }: { cookies: import("astro").AstroCookies; request: Request }) {
  const auth = await getAdmin(cookies, request);
  if (!auth) return json({ error: "No autorizado." }, 401);
  const [{ data, error }, { data: roles, error: rolesError }] = await Promise.all([
    auth.db.from("employees").select("id, full_name, role, active, hired_on, day_off_weekdays, created_at, updated_at").order("active", { ascending: false }).order("full_name"),
    auth.db.from("employee_roles").select("name").eq("active", true).order("name"),
  ]);
  return error || rolesError ? json({ error: "No se pudo cargar el personal y sus cargos." }, 500) : json({ employees: data, roles: roles?.map((role) => role.name) ?? [] });
}

export async function POST({ request, cookies }: { request: Request; cookies: import("astro").AstroCookies }) {
  if (!isSameOrigin(request)) return json({ error: "Solicitud no permitida." }, 403);
  const auth = await getAdmin(cookies, request);
  if (!auth) return json({ error: "No autorizado." }, 401);
  const body = await readJson(request);
  const dayOff = body?.day_off_weekdays === undefined ? [] : parseWeekdays(body.day_off_weekdays);
  if (!body || !validText(body.full_name, 120) || !validText(body.role, 80)
    || !/^\d{4}-\d{2}-\d{2}$/.test(String(body.hired_on)) || dayOff === null) {
    return json({ error: "Revisa nombre, cargo, fecha y día de descanso." }, 400);
  }
  const { data: role } = await auth.db.from("employee_roles").select("name").eq("name", body.role).eq("active", true).maybeSingle();
  if (!role) return json({ error: "Selecciona un cargo activo en Ajustes." }, 400);
  const { data, error } = await auth.db.rpc("admin_create_employee", {
    p_actor: auth.user.id, p_full_name: String(body.full_name).trim(), p_role: body.role,
    p_hired_on: body.hired_on,
  });
  if (error) return json({ error: "No se pudo crear el trabajador." }, 400);
  if (dayOff.length) {
    const { error: dayOffError } = await auth.db.rpc("admin_set_employee_day_off", {
      p_actor: auth.user.id, p_employee_id: data.id, p_day_off_weekdays: dayOff,
    });
    if (dayOffError) return json({ error: "El trabajador se creó, pero no se pudo guardar su día de descanso." }, 500);
  }
  return json({ employee: { id: data.id, full_name: data.full_name, role: data.role, active: data.active, hired_on: data.hired_on, day_off_weekdays: dayOff } }, 201);
}
