import { getAdmin, json, limaDate, limaMidnight, weekStartLima } from "../../../lib/admin";
import { overlapHours } from "../../../lib/attendance";

export const prerender = false;

export async function GET({ cookies, request }: { cookies: import("astro").AstroCookies; request: Request }) {
  const auth = await getAdmin(cookies, request);
  if (!auth) return json({ error: "No autorizado." }, 401);
  const now = new Date();
  const today = limaDate(now);
  const todayStart = limaMidnight(today);
  const tomorrow = new Date(todayStart.getTime() + 86_400_000);
  const week = weekStartLima(now);
  const weekStart = limaMidnight(week);

  const [employees, activeMenu] = await Promise.all([
    auth.db.from("employees").select("id").eq("active", true),
    auth.db.from("menu_versions").select("title").eq("is_active", true).maybeSingle(),
  ]);
  if (employees.error || activeMenu.error) {
    return json({ error: "No se pudieron cargar los datos del resumen. Verifica que aplicaste las migraciones SQL." }, 503);
  }
  const activeIds = (employees.data ?? []).map((employee: any) => employee.id);
  let todayShifts: any[] = [];
  let weekShifts: any[] = [];
  if (activeIds.length) {
    const [todayResult, weekResult] = await Promise.all([
      auth.db.from("attendance").select("clock_in, clock_out").in("employee_id", activeIds)
        .lt("clock_in", tomorrow.toISOString())
        .or(`clock_out.is.null,clock_out.gt.${todayStart.toISOString()}`),
      auth.db.from("attendance").select("clock_in, clock_out").in("employee_id", activeIds)
        .lt("clock_in", now.toISOString())
        .or(`clock_out.is.null,clock_out.gt.${weekStart.toISOString()}`),
    ]);
    if (todayResult.error || weekResult.error) {
      return json({ error: "No se pudieron cargar los datos del resumen. Verifica que aplicaste las migraciones SQL." }, 503);
    }
    todayShifts = todayResult.data ?? [];
    weekShifts = weekResult.data ?? [];
  }
  const nowMs = now.getTime();
  const todayHours = todayShifts.reduce((sum: number, shift: any) => (
    sum + overlapHours(shift.clock_in, shift.clock_out, todayStart.getTime(), tomorrow.getTime(), nowMs)
  ), 0);
  const weekHours = weekShifts.reduce((sum: number, shift: any) => (
    sum + overlapHours(shift.clock_in, shift.clock_out, weekStart.getTime(), nowMs, nowMs)
  ), 0);
  return json({
    date: today,
    activeEmployees: activeIds.length,
    activeMenuTitle: activeMenu.data?.title ?? null,
    todayHours: Number(todayHours.toFixed(2)),
    weekHours: Number(weekHours.toFixed(2)),
  });
}
