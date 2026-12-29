import type { AstroCookies } from "astro";
import { createAuthClient, createDatabaseClient } from "./supabase";
import { formatLimaDateTime } from "./date-time";

export async function getAdmin(cookies: AstroCookies, request: Request, options: { localClaims?: boolean } = {}) {
  const auth = createAuthClient(cookies, request);
  let userId: string | undefined;
  let authError = false;
  if (options.localClaims) {
    // Page shells contain no private records; validate their signed token locally.
    const { data, error } = await auth.auth.getClaims();
    authError = Boolean(error);
    if (!error && typeof data?.claims.sub === "string") userId = data.claims.sub;
  } else {
    // API routes also check live Auth state before returning or changing data.
    const { data: { user }, error } = await auth.auth.getUser();
    authError = Boolean(error);
    if (!error) userId = user?.id;
  }
  if (authError || typeof userId !== "string" || !userId) return null;

  const db = createDatabaseClient();
  const { data: admin, error: adminError } = await db
    .from("admin_users")
    .select("user_id, full_name, active")
    .eq("user_id", userId)
    .eq("active", true)
    .maybeSingle();

  if (adminError || !admin) return null;
  return { user: { id: userId }, admin, db };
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
  const weekday = limaDateObj.getUTCDay();
  limaDateObj.setUTCDate(limaDateObj.getUTCDate() - weekday);
  return limaDateObj.toISOString().slice(0, 10);
}

export function formatLima(iso: string | null) {
  return iso ? formatLimaDateTime(iso) : "—";
}
