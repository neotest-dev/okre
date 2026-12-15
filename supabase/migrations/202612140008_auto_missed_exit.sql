-- Close expired open shifts with an explicit automatic-missed marker so they
-- no longer look in-progress or block a later shift. clock_out stores the
-- window deadline as an estimated end; UI/reporting must show "Sin marcación".
-- Run manually after reviewing, following prior migrations.
alter table public.attendance
  drop constraint if exists attendance_source_check;
alter table public.attendance
  add constraint attendance_source_check
  check (source in ('kiosk', 'admin_correction', 'automatic_missed'));

create or replace function public.mark_missed_attendance()
returns integer
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_shift public.attendance;
  v_local_start timestamp without time zone;
  v_deadline_local timestamp without time zone;
  v_deadline timestamptz;
  v_now timestamptz := clock_timestamp();
  v_marked integer := 0;
begin
  for v_shift in
    select * from public.attendance
    where clock_out is null
    order by clock_in
    for update skip locked
  loop
    v_local_start := v_shift.clock_in at time zone 'America/Lima';
    if v_local_start::time between time '07:30' and time '17:00' then
      v_deadline_local := v_local_start::date + time '17:00';
    elsif v_local_start::time >= time '17:30' then
      v_deadline_local := (v_local_start::date + 1) + time '00:30';
    elsif v_local_start::time <= time '00:30' then
      v_deadline_local := v_local_start::date + time '00:30';
    else
      -- Legacy/out-of-window starts are left for an administrator to correct.
      continue;
    end if;

    v_deadline := v_deadline_local at time zone 'America/Lima';
    if v_now <= v_deadline then continue; end if;

    update public.attendance
      set clock_out = v_deadline, source = 'automatic_missed', updated_at = v_now
      where id = v_shift.id and clock_out is null;
    if found then
      insert into public.audit_logs(device_id, action, entity_type, entity_id, reason, before_data, after_data)
        values (
          v_shift.device_id,
          'attendance.exit_missed',
          'attendance',
          v_shift.id::text,
          'No se marcó salida antes de vencer la ventana del turno.',
          jsonb_build_object('clock_in', v_shift.clock_in, 'clock_out', null, 'source', v_shift.source),
          jsonb_build_object('clock_out_deadline', v_deadline, 'source', 'automatic_missed')
        );
      v_marked := v_marked + 1;
    end if;
  end loop;
  return v_marked;
end;
$$;

revoke all on function public.mark_missed_attendance() from public, anon, authenticated;
grant execute on function public.mark_missed_attendance() to service_role;
