import { getAdmin, isSameOrigin, json, readJson } from "../../../../lib/admin";

export const prerender = false;

export async function DELETE({ request, cookies, params }: { request: Request; cookies: import("astro").AstroCookies; params: { id?: string } }) {
  if (!isSameOrigin(request)) return json({ error: "Solicitud no permitida." }, 403);
  const auth = await getAdmin(cookies, request);
  if (!auth) return json({ error: "No autorizado." }, 401);
  const { data: device, error } = await auth.db.from("authorized_devices")
    .update({ revoked_at: new Date().toISOString() }).eq("id", params.id!).is("revoked_at", null)
    .select("id, label").maybeSingle();
  if (error || !device) return json({ error: "Dispositivo no encontrado o ya revocado." }, 404);
  await auth.db.from("audit_logs").insert({ actor_id: auth.user.id, action: "device.revoked", entity_type: "device", entity_id: device.id, after_data: { label: device.label } });
  return json({ ok: true });
}

export async function POST({ request, cookies, params }: { request: Request; cookies: import("astro").AstroCookies; params: { id?: string } }) {
  if (!isSameOrigin(request)) return json({ error: "Solicitud no permitida." }, 403);
  const auth = await getAdmin(cookies, request);
  if (!auth) return json({ error: "No autorizado." }, 401);
  const body = await readJson(request);
  if (!params.id || !/^[0-9a-f]{8}-[0-9a-f]{4}-[1-8][0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$/i.test(params.id)
    || typeof body?.reason !== "string" || body.reason.trim().length < 3 || body.reason.length > 1000) {
    return json({ error: "Indica un dispositivo válido y un motivo de al menos tres caracteres." }, 400);
  }
  const { data, error } = await auth.db.rpc("admin_delete_device", {
    p_actor: auth.user.id, p_device_id: params.id, p_reason: body.reason.trim(),
  });
  if (error) return json({ error: "No se pudo eliminar el dispositivo. Vuelve a cargar la lista y prueba otra vez." }, 400);
  return json({ ok: true, device: data });
}
