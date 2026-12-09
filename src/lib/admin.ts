import type { AstroCookies } from "astro";
import { createAuthClient, createDatabaseClient } from "./supabase";

export async function getAdmin(cookies: AstroCookies, request: Request) {
  const auth = createAuthClient(cookies, request);
  const { data: { user }, error } = await auth.auth.getUser();
  if (error || !user) return null;

  const db = createDatabaseClient();
  const { data: admin, error: adminError } = await db
    .from("admin_users")
    .select("user_id, full_name, active")
    .eq("user_id", user.id)
    .eq("active", true)
    .maybeSingle();

  if (adminError || !admin) return null;
  return { user, admin, db };
}

export function json(data: unknown, status = 200) {
  return Response.json(data, { status, headers: { "Cache-Control": "no-store" } });
}

export function isSameOrigin(request: Request) {
  const origin = request.headers.get("origin");
  return !!origin && origin === new URL(request.url).origin;
}

export async function readJson(request: Request): Promise<Record<string, unknown> | null> {
  try {
    const value: unknown = await request.json();
    return value !== null && typeof value === "object" && !Array.isArray(value)
      ? value as Record<string, unknown>
      : null;
  } catch {
    return null;
  }
}

export function validText(value: unknown, max = 120): value is string {
  return typeof value === "string" && value.trim().length > 0 && value.trim().length <= max;
}

export function limaDate(date = new Date()) {
  return new Intl.DateTimeFormat("en-CA", {
    timeZone: "America/Lima", year: "numeric", month: "2-digit", day: "2-digit",
  }).format(date);
}

export function limaMidnight(date: string) {
  // Lima uses UTC-05:00. Construct the boundary in that zone, not the Vercel host zone.
  return new Date(`${date}T05:00:00.000Z`);
}

export function weekStartLima(date = new Date()) {
  const ymd = limaDate(date);
  const limaDateObj = new Date(`${ymd}T12:00:00.000Z`);
  const weekday = (limaDateObj.getUTCDay() + 6) % 7;
  limaDateObj.setUTCDate(limaDateObj.getUTCDate() - weekday);
  return limaDateObj.toISOString().slice(0, 10);
}

export function formatLima(iso: string | null) {
  if (!iso) return "—";
  return new Intl.DateTimeFormat("es-PE", {
    timeZone: "America/Lima", dateStyle: "short", timeStyle: "short",
  }).format(new Date(iso));
}
