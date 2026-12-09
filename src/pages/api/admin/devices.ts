import { createHash, randomBytes } from "node:crypto";
import { getAdmin, isSameOrigin, json, validText } from "../../../lib/admin";
import { createAuthClient } from "../../../lib/supabase";

export const prerender = false;
export async function GET({ cookies, request }: { cookies: import("astro").AstroCookies; request: Request }) {
  const auth = await getAdmin(cookies, request);
  if (!auth) return json({ error: "No autorizado." }, 401);
  const { data, error } = await auth.db.from("authorized_devices")
    .select("id, label, created_at, revoked_at").order("created_at", { ascending: false });
  return error ? json({ error: "No se pudieron cargar los dispositivos." }, 500) : json({ devices: data });
}

export async function POST({ request, cookies }: { request: Request; cookies: import("astro").AstroCookies }) {
  if (!isSameOrigin(request)) return json({ error: "Solicitud no permitida." }, 403);
  const auth = await getAdmin(cookies, request);
  if (!auth) return json({ error: "No autorizado." }, 401);
  const body = await request.json().catch(() => null) as Record<string, unknown> | null;
  if (!body || !validText(body.label, 100)) return json({ error: "Escribe un nombre para este dispositivo." }, 400);
  const token = randomBytes(32).toString("base64url");
  const tokenHash = createHash("sha256").update(token).digest("hex");
  const { data, error } = await auth.db.rpc("admin_authorize_device", {
    p_actor: auth.user.id, p_label: String(body.label).trim(), p_token_hash: tokenHash,
  });
  if (error) return json({ error: "No se pudo autorizar el dispositivo." }, 500);
  // Caja is a shared device: keep only the kiosk cookie after setup, never the
  // administrator's session where employees could later reopen the dashboard.
  await createAuthClient(cookies, request).auth.signOut();
  cookies.set("okre_kiosk", token, {
    httpOnly: true, secure: import.meta.env.PROD, sameSite: "strict", path: "/", maxAge: 60 * 60 * 24 * 365,
  });
  return json({ device: { id: data.id, label: data.label }, message: "Dispositivo autorizado. Guarda el nombre para reconocerlo." }, 201);
}
