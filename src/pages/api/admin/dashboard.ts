import { getAdmin, json, limaDate, limaMidnight, weekStartLima } from "../../../lib/admin";

export const prerender = false;
const SHIFT_SELECT = "id, employee_id, clock_in, clock_out, source, employee:employees(id, full_name, role)";

function overlapHours(shift: any, from: number, to: number, now: number) {
  const start = Math.max(new Date(shift.clock_in).getTime(), from);
  const end = Math.min(shift.clock_out ? new Date(shift.clock_out).getTime() : now, to);
  return Math.max(0, end - start) / 3_600_000;
}

export async function GET({ cookies, request }: { cookies: import("astro").AstroCookies; request: Request }) {
  const auth = await getAdmin(cookies, request);
  if (!auth) return json({ error: "No autorizado." }, 401);
  const now = new Date();
  const today = limaDate(now);
  const todayStart = limaMidnight(today);
  const tomorrow = new Date(todayStart.getTime() + 86_400_000);
  const week = weekStartLima(now);
  const weekStart = limaMidnight(week);

  const { error: missedError } = await auth.db.rpc("mark_missed_attendance");
  if (missedError) return json({ error: "No se pudieron actualizar turnos vencidos. Verifica la migración SQL." }, 503);

  const [employees, open, todayShifts, weekShifts, recent] = await Promise.all([
    auth.db.from("employees").select("id", { count: "exact", head: true }).eq("active", true),
    auth.db.from("attendance").select(SHIFT_SELECT).is("clock_out", null).order("clock_in", { ascending: false }),
    auth.db.from("attendance").select(SHIFT_SELECT).lt("clock_in", tomorrow.toISOString())
      .or(`clock_out.is.null,clock_out.gt.${todayStart.toISOString()}`),
    auth.db.from("attendance").select(SHIFT_SELECT).lt("clock_in", now.toISOString())
      .or(`clock_out.is.null,clock_out.gt.${weekStart.toISOString()}`),
    auth.db.from("attendance").select(SHIFT_SELECT).order("clock_in", { ascending: false }).limit(12),
  ]);
  if ([employees, open, todayShifts, weekShifts, recent].some((result) => result.error)) {
    return json({ error: "No se pudieron cargar los datos del dashboard. Verifica que aplicaste la migración SQL." }, 503);
  }
  const nowMs = now.getTime();
  const todayHours = (todayShifts.data ?? []).reduce((sum: number, s: any) => sum + overlapHours(s, todayStart.getTime(), tomorrow.getTime(), nowMs), 0);
  const weekHours = (weekShifts.data ?? []).reduce((sum: number, s: any) => sum + overlapHours(s, weekStart.getTime(), nowMs, nowMs), 0);
  return json({
    date: today, activeEmployees: employees.count ?? 0, present: open.data?.length ?? 0,
    openShifts: open.data?.length ?? 0,
    closedToday: (todayShifts.data ?? []).filter((s: any) => {
      const clockOut = s.clock_out ? new Date(s.clock_out).getTime() : 0;
      return s.source !== "automatic_missed" && clockOut >= todayStart.getTime() && clockOut < tomorrow.getTime();
    }).length,
    todayHours: Number(todayHours.toFixed(2)), weekHours: Number(weekHours.toFixed(2)),
    open: open.data ?? [], recent: recent.data ?? [],
  });
}
