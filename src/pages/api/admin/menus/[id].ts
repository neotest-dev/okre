import { getAdmin, isSameOrigin, json, readJson, validText } from "../../../../lib/admin";
import { isValidMenuData } from "../../../../lib/menu-validation";

export const prerender = false;

export async function PATCH({ cookies, request, params }: { cookies: import("astro").AstroCookies; request: Request; params: { id?: string } }) {
  if (!isSameOrigin(request)) return json({ error: "Solicitud no permitida." }, 403);
  const auth = await getAdmin(cookies, request);
  if (!auth) return json({ error: "No autorizado." }, 401);
  const body = await readJson(request);
  if (!body || !params.id || !validText(body.title, 120) || !isValidMenuData(body.menu_data)) {
    return json({ error: "Revisa el nombre y el contenido de la carta." }, 400);
  }
  const { data, error } = await auth.db.rpc("admin_save_menu_version", {
    p_actor: auth.user.id, p_menu_id: params.id, p_title: String(body.title).trim(), p_menu_data: body.menu_data,
  });
  if (error) return json({ error: error.message.includes("active_menu_is_immutable")
    ? "La carta activa no se edita directamente. Crea un borrador y publícalo cuando esté listo."
    : "No se pudo guardar. Revisa que la carta tenga categorías y platos válidos." }, 400);
  return json({ menu: data });
}

export async function POST({ cookies, request, params }: { cookies: import("astro").AstroCookies; request: Request; params: { id?: string } }) {
  if (!isSameOrigin(request)) return json({ error: "Solicitud no permitida." }, 403);
  const auth = await getAdmin(cookies, request);
  if (!auth) return json({ error: "No autorizado." }, 401);
  if (!params.id) return json({ error: "Carta inválida." }, 400);
  const { data, error } = await auth.db.rpc("admin_publish_menu_version", {
    p_actor: auth.user.id, p_menu_id: params.id,
  });
  if (error) return json({ error: "No se pudo activar la carta. Guarda primero el borrador." }, 400);
  return json({ menu: data, message: "Carta publicada en el QR." });
}

export async function DELETE({ cookies, request, params }: { cookies: import("astro").AstroCookies; request: Request; params: { id?: string } }) {
  if (!isSameOrigin(request)) return json({ error: "Solicitud no permitida." }, 403);
  const auth = await getAdmin(cookies, request);
  if (!auth) return json({ error: "No autorizado." }, 401);
  if (!params.id) return json({ error: "Carta inválida." }, 400);
  const { data, error } = await auth.db.rpc("admin_delete_menu_version", {
    p_actor: auth.user.id, p_menu_id: params.id,
  });
  if (error) return json({ error: error.message.includes("active_menu_cannot_be_deleted")
    ? "La carta activa no se puede eliminar. Publica otra carta primero."
    : "No se pudo eliminar el borrador." }, 400);
  return json({ deleted: data });
}
