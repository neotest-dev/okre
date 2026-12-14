import { createDatabaseClient } from "../../lib/supabase";
import { isSameOrigin, json, readJson } from "../../lib/admin";

export const prerender = false;

export async function POST({ request, cookies }: { request: Request; cookies: import("astro").AstroCookies }) {
  if (!isSameOrigin(request)) return json({ error: "Solicitud no permitida." }, 403);
  const token = cookies.get("okre_kiosk")?.value;
  if (!token) return json({ error: "Este equipo no está autorizado. Pide al administrador que lo autorice." }, 401);
  const body = await readJson(request);
  if (!body || !/^\d{6}$/.test(String(body.pin)) || !["identify", "in", "out"].includes(String(body.action))) {
    return json({ error: "Ingresa tu PIN de seis dígitos." }, 400);
  }
  const db = createDatabaseClient();
  const isIdentify = body.action === "identify";
  const { data, error } = isIdentify
    ? await db.rpc("attendance_identify", { p_device_token: token, p_pin: body.pin })
    : await db.rpc("attendance_punch", { p_device_token: token, p_pin: body.pin, p_action: body.action });
  if (error) return json({ error: "No se pudo registrar. Intenta de nuevo." }, 500);
  if (!data?.ok) {
    const messages: Record<string, string> = {
      invalid_pin: "PIN incorrecto. Revisa los seis dígitos.",
      rate_limited: "Demasiados intentos. Espera 15 minutos o pide ayuda al administrador.",
      device_not_authorized: "Este dispositivo fue revocado. Pide al administrador que lo autorice de nuevo.",
      already_clocked_in: "Ya tienes una entrada abierta. Marca salida antes de volver a entrar.",
      no_open_shift: "No encontramos una entrada pendiente para marcar salida.",
      outside_entry_window: "La entrada puede marcarse en cualquier momento del turno: día 08:00–17:00; noche 17:30–00:30 (hora de Lima).",
      outside_exit_window: "La salida puede marcarse en la misma ventana del turno; primero necesitas una entrada abierta.",
      invalid_shift_start: "No se pudo identificar el turno abierto. Pide ayuda al administrador.",
      invalid_request: "Solicitud inválida.",
    };
    return json({ error: messages[data?.code] ?? "No se pudo registrar la asistencia.", code: data?.code }, data?.code === "device_not_authorized" ? 401 : 400);
  }
  if (isIdentify) return json({ employee: { name: data.name, role: data.role } });
  return json({ result: data });
}
