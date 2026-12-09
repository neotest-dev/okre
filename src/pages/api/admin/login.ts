import { createAuthClient, createDatabaseClient } from "../../../lib/supabase";
import { isSameOrigin, json, readJson, validText } from "../../../lib/admin";

export const prerender = false;

export async function POST({ request, cookies }: { request: Request; cookies: import("astro").AstroCookies }) {
  if (!isSameOrigin(request)) return json({ error: "Solicitud no permitida." }, 403);
  const body = await readJson(request);
  if (!body || !validText(body.email, 254) || !validText(body.password, 200)) return json({ error: "Completa correo y contraseña." }, 400);

  const auth = createAuthClient(cookies, request);
  const { data, error } = await auth.auth.signInWithPassword({
    email: body.email.trim(), password: body.password,
  });
  if (error || !data.user) return json({ error: "Correo o contraseña incorrectos." }, 401);

  const db = createDatabaseClient();
  const { data: admin, error: adminError } = await db.from("admin_users")
    .select("user_id, active").eq("user_id", data.user.id).eq("active", true).maybeSingle();
  if (adminError || !admin) {
    await auth.auth.signOut();
    return json({ error: "Este usuario no está autorizado como administrador." }, 403);
  }
  return json({ ok: true });
}
