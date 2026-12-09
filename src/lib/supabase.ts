import { createServerClient } from "@supabase/ssr";
import { createClient } from "@supabase/supabase-js";
import type { AstroCookies } from "astro";

const url = import.meta.env.SUPABASE_URL;
const publishableKey = import.meta.env.SUPABASE_PUBLISHABLE_KEY;
const secretKey = import.meta.env.SUPABASE_SECRET_KEY;

function requestCookies(request: Request) {
  return (request.headers.get("cookie") ?? "").split(";").flatMap((part) => {
    const separator = part.indexOf("=");
    if (separator < 0) return [];
    const name = part.slice(0, separator).trim();
    const raw = part.slice(separator + 1).trim();
    if (!name) return [];
    try { return [{ name, value: decodeURIComponent(raw) }]; }
    catch { return [{ name, value: raw }]; }
  });
}

export function createAuthClient(cookies: AstroCookies, request: Request) {
  if (!url || !publishableKey) throw new Error("Supabase Auth no está configurado.");
  return createServerClient(url, publishableKey, {
    cookies: {
      getAll: () => requestCookies(request),
      setAll: (updates) => {
        for (const { name, value, options } of updates) {
          cookies.set(name, value, { ...options, path: "/", sameSite: "lax", secure: import.meta.env.PROD });
        }
      },
    },
  });
}

export function createDatabaseClient() {
  if (!url || !secretKey) throw new Error("Supabase Secret key no está configurada en el servidor.");
  return createClient(url, secretKey, {
    auth: { autoRefreshToken: false, persistSession: false, detectSessionInUrl: false },
  });
}

export const supabasePublicUrl = url;
