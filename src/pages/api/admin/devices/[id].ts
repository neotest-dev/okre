import { getAdmin, isSameOrigin, json } from "../../../../lib/admin";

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
