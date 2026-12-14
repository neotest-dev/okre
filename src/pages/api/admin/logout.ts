import { createAuthClient } from "../../../lib/supabase";
import { isSameOrigin, json } from "../../../lib/admin";

export const prerender = false;

export async function POST({ request, cookies }: { request: Request; cookies: import("astro").AstroCookies }) {
  if (!isSameOrigin(request)) return json({ error: "Solicitud no permitida." }, 403);
  const kioskAuthorized = Boolean(cookies.get("okre_kiosk")?.value);
  await createAuthClient(cookies, request).auth.signOut();
  return json({ ok: true, kioskAuthorized });
}
