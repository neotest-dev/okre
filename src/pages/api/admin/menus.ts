import { getAdmin, isSameOrigin, json, readJson, validText } from "../../../lib/admin";
import { isValidMenuData } from "../../../lib/menu-validation";
import currentJson from "../../../data/menu.json";

export const prerender = false;

export async function GET({ cookies, request }: { cookies: import("astro").AstroCookies; request: Request }) {
  const auth = await getAdmin(cookies, request);
  if (!auth) return json({ error: "No autorizado." }, 401);
  const { data, error } = await auth.db.from("menu_versions")
    .select("id, title, menu_data, is_active, created_at, updated_at")
    .order("updated_at", { ascending: false });
  if (error) return json({ error: "No se pudieron cargar las cartas. Revisa que aplicaste la migración de menús." }, 503);
  return json({ menus: data ?? [], fallbackAvailable: isValidMenuData(currentJson) });
}

export async function POST({ cookies, request }: { cookies: import("astro").AstroCookies; request: Request }) {
  if (!isSameOrigin(request)) return json({ error: "Solicitud no permitida." }, 403);
  const auth = await getAdmin(cookies, request);
  if (!auth) return json({ error: "No autorizado." }, 401);
  const body = await readJson(request);
  if (!body || !validText(body.title, 120)) return json({ error: "Escribe un nombre para la carta." }, 400);

  let menuData: unknown;
  if (body.source === "json") {
    menuData = currentJson;
  } else if (typeof body.source_id === "string") {
    const { data: source, error } = await auth.db.from("menu_versions")
      .select("menu_data").eq("id", body.source_id).maybeSingle();
    if (error || !source) return json({ error: "No se encontró la carta para copiar." }, 404);
    menuData = source.menu_data;
  } else {
    return json({ error: "Elige una carta base para crear el borrador." }, 400);
  }
  if (!isValidMenuData(menuData)) return json({ error: "La carta base tiene un formato inválido." }, 400);
  const { data, error } = await auth.db.rpc("admin_create_menu_version", {
    p_actor: auth.user.id, p_title: String(body.title).trim(), p_menu_data: menuData,
  });
  if (error) return json({ error: "No se pudo crear el borrador de carta." }, 400);
  return json({ menu: data }, 201);
}
