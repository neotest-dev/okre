-- Manual shift entry within the 07:00–01:00 operating window, correction
-- rules for the same window, and days without records treated directly as
-- absences (Falta) with an optional note. Multiple shifts per worker/day remain
-- allowed. Run manually after reviewing, following migration 012.

-- 1. Existing manual "day off" classifications become faults; weekly rest
-- days continue to be configured in employees.day_off_weekdays.
update public.attendance_day_status
  set status = 'absence', updated_at = now()
  where status = 'day_off';

alter table public.attendance_day_status
  drop constraint if exists attendance_day_status_status_check;
alter table public.attendance_day_status
  add constraint attendance_day_status_status_check
  check (status = 'absence');

create or replace function public.admin_set_attendance_day_status(
  p_actor uuid,
  p_employee_id uuid,
  p_work_date date,
  p_status text,
  p_note text default null
) returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_employee public.employees;
  v_before public.attendance_day_status;
  v_after public.attendance_day_status;
  v_had_before boolean;
begin
  perform public.assert_active_admin(p_actor);
  if p_work_date is null
    or (p_status is not null and p_status <> 'absence')
    or length(coalesce(p_note, '')) > 1000 then
    raise exception 'invalid_attendance_day_status';
  end if;

  select * into v_employee from public.employees
    where id = p_employee_id for update;
  if not found then raise exception 'employee_not_found'; end if;

  if exists (
    select 1 from public.attendance a
    where a.employee_id = p_employee_id
      and (
        case
          when (a.clock_in at time zone 'America/Lima')::time < time '01:00'
            then (a.clock_in at time zone 'America/Lima')::date - 1
          else (a.clock_in at time zone 'America/Lima')::date
        end
      ) = p_work_date
  ) then
    raise exception 'attendance_exists_for_day';
  end if;

  select * into v_before from public.attendance_day_status
    where employee_id = p_employee_id and work_date = p_work_date for update;
  v_had_before := found;

  if p_status is null then
    if not v_had_before then return jsonb_build_object('ok', true, 'cleared', false); end if;
    delete from public.attendance_day_status
      where employee_id = p_employee_id and work_date = p_work_date;
    insert into public.audit_logs(actor_id, action, entity_type, entity_id, before_data, after_data)
      values (p_actor, 'attendance.day_status_cleared', 'employee', p_employee_id::text,
        to_jsonb(v_before), jsonb_build_object('work_date', p_work_date, 'status', null));
    return jsonb_build_object('ok', true, 'cleared', true);
  end if;

  insert into public.attendance_day_status(employee_id, work_date, status, note, updated_by, updated_at)
    values (p_employee_id, p_work_date, 'absence', nullif(trim(p_note), ''), p_actor, now())
    on conflict(employee_id, work_date) do update set
      status = 'absence',
      note = excluded.note,
      updated_by = excluded.updated_by,
      updated_at = now()
    returning * into v_after;

  insert into public.audit_logs(actor_id, action, entity_type, entity_id, reason, before_data, after_data)
    values (
      p_actor,
      'attendance.day_status_changed',
      'employee',
      p_employee_id::text,
      nullif(trim(p_note), ''),
      case when v_had_before then to_jsonb(v_before) else null end,
      to_jsonb(v_after)
    );
  return jsonb_build_object('ok', true, 'status', to_jsonb(v_after));
end;
$$;

-- 2. Manual creation: the workday window runs from 07:00 on work_date to
-- 01:00 on the next day. Clock times before 07:00 are interpreted as after
-- midnight of the following day. Multiple shifts per worker/day are allowed.
create or replace function public.admin_create_attendance(
  p_actor uuid,
  p_employee_id uuid,
  p_work_date date,
  p_clock_in time,
  p_clock_out time,
  p_note text default null
) returns public.attendance
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_employee public.employees;
  v_shift public.attendance;
  v_clock_in timestamptz;
  v_clock_out timestamptz;
  v_window_start timestamptz;
  v_window_end timestamptz;
begin
  perform public.assert_active_admin(p_actor);
  if p_work_date is null or p_clock_in is null or p_clock_out is null
    or p_clock_in = p_clock_out
    or length(coalesce(p_note, '')) > 1000 then
    raise exception 'invalid_shift';
  end if;

  select * into v_employee from public.employees where id = p_employee_id;
  if not found then raise exception 'employee_not_found'; end if;
  if p_work_date < v_employee.hired_on then raise exception 'shift_before_hire'; end if;

  v_window_start := (p_work_date::timestamp + time '07:00') at time zone 'America/Lima';
  v_window_end := ((p_work_date + 1)::timestamp + time '01:00') at time zone 'America/Lima';

  if p_clock_in < time '07:00' then
    v_clock_in := ((p_work_date + 1)::timestamp + p_clock_in) at time zone 'America/Lima';
  else
    v_clock_in := (p_work_date::timestamp + p_clock_in) at time zone 'America/Lima';
  end if;
  if p_clock_out < time '07:00' then
    v_clock_out := ((p_work_date + 1)::timestamp + p_clock_out) at time zone 'America/Lima';
  else
    v_clock_out := (p_work_date::timestamp + p_clock_out) at time zone 'America/Lima';
  end if;

  if v_clock_in < v_window_start or v_clock_in >= v_window_end
    or v_clock_out <= v_clock_in or v_clock_out > v_window_end then
    raise exception 'invalid_shift_window';
  end if;

  insert into public.attendance(employee_id, clock_in, clock_out, source)
    values (p_employee_id, v_clock_in, v_clock_out, 'admin_manual')
    returning * into v_shift;

  insert into public.audit_logs(actor_id, action, entity_type, entity_id, reason, after_data)
    values (
      p_actor,
      'attendance.created',
      'attendance',
      v_shift.id::text,
      nullif(trim(p_note), ''),
      jsonb_build_object(
        'employee_id', p_employee_id,
        'work_date', p_work_date,
        'clock_in', v_clock_in,
        'clock_out', v_clock_out,
        'source', 'admin_manual'
      )
    );
  return v_shift;
end;
$$;

-- 3. Corrections use the same 07:00–01:00 window. The operational work date is
-- derived from clock_in; entries at 00:00–00:59 belong to the previous day.
create or replace function public.admin_correct_attendance(
  p_actor uuid,
  p_attendance_id uuid,
  p_clock_in timestamptz,
  p_clock_out timestamptz,
  p_reason text
) returns public.attendance
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_before public.attendance;
  v_after public.attendance;
  v_local_in timestamp without time zone;
  v_work_date date;
  v_window_start timestamptz;
  v_window_end timestamptz;
begin
  perform public.assert_active_admin(p_actor);
  if length(trim(coalesce(p_reason, ''))) < 3 or length(p_reason) > 1000 then
    raise exception 'correction_reason_required';
  end if;
  select * into v_before from public.attendance where id = p_attendance_id for update;
  if not found then raise exception 'attendance_not_found'; end if;
  if p_clock_in is null or (p_clock_out is not null and p_clock_out <= p_clock_in) then
    raise exception 'invalid_shift_window';
  end if;

  v_local_in := p_clock_in at time zone 'America/Lima';
  v_work_date := v_local_in::date;
  if v_local_in::time < time '01:00' then
    v_work_date := v_work_date - 1;
  end if;
  v_window_start := (v_work_date::timestamp + time '07:00') at time zone 'America/Lima';
  v_window_end := ((v_work_date + 1)::timestamp + time '01:00') at time zone 'America/Lima';

  if p_clock_in < v_window_start or p_clock_in >= v_window_end
    or (p_clock_out is not null and p_clock_out > v_window_end) then
    raise exception 'invalid_shift_window';
  end if;

  update public.attendance set clock_in = p_clock_in, clock_out = p_clock_out,
    source = 'admin_correction', updated_at = now() where id = p_attendance_id returning * into v_after;
  insert into public.audit_logs(actor_id, action, entity_type, entity_id, reason, before_data, after_data)
    values (p_actor, 'attendance.corrected', 'attendance', p_attendance_id::text, trim(p_reason),
      jsonb_build_object('clock_in', v_before.clock_in, 'clock_out', v_before.clock_out),
      jsonb_build_object('clock_in', v_after.clock_in, 'clock_out', v_after.clock_out));
  return v_after;
end;
$$;

revoke all on function public.admin_set_attendance_day_status(uuid,uuid,date,text,text) from public, anon, authenticated;
revoke all on function public.admin_create_attendance(uuid,uuid,date,time,time,text) from public, anon, authenticated;
revoke all on function public.admin_correct_attendance(uuid,uuid,timestamptz,timestamptz,text) from public, anon, authenticated;
grant execute on function public.admin_set_attendance_day_status(uuid,uuid,date,text,text) to service_role;
grant execute on function public.admin_create_attendance(uuid,uuid,date,time,time,text) to service_role;
grant execute on function public.admin_correct_attendance(uuid,uuid,timestamptz,timestamptz,text) to service_role;
