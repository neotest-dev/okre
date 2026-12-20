-- Allow manual shifts to stay open while work is in progress: the entry is
-- registered first and the exit can be recorded later. Only one open shift per
-- employee is allowed by attendance_one_open_shift_per_employee. Completing an
-- open shift without changing its entry does not require a correction reason.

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
  if p_work_date is null or p_clock_in is null
    or (p_clock_out is not null and p_clock_in = p_clock_out)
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
  if v_clock_in < v_window_start or v_clock_in >= v_window_end then
    raise exception 'invalid_shift_window';
  end if;

  if p_clock_out is null then
    v_clock_out := null;
  else
    if p_clock_out < time '07:00' then
      v_clock_out := ((p_work_date + 1)::timestamp + p_clock_out) at time zone 'America/Lima';
    else
      v_clock_out := (p_work_date::timestamp + p_clock_out) at time zone 'America/Lima';
    end if;
    if v_clock_out <= v_clock_in or v_clock_out > v_window_end then
      raise exception 'invalid_shift_window';
    end if;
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
  v_reason text;
begin
  perform public.assert_active_admin(p_actor);
  v_reason := trim(coalesce(p_reason, ''));
  if p_clock_in is null or (p_clock_out is not null and p_clock_out <= p_clock_in) then
    raise exception 'invalid_shift_window';
  end if;
  if length(v_reason) > 1000 then raise exception 'correction_reason_required'; end if;

  select * into v_before from public.attendance where id = p_attendance_id for update;
  if not found then raise exception 'attendance_not_found'; end if;

  if length(v_reason) < 3 then
    if v_before.clock_out is null
      and p_clock_out is not null
      and p_clock_in = v_before.clock_in
      and length(v_reason) = 0 then
      v_reason := 'Salida de turno en curso';
    else
      raise exception 'correction_reason_required';
    end if;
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
    values (p_actor, 'attendance.corrected', 'attendance', p_attendance_id::text, v_reason,
      jsonb_build_object('clock_in', v_before.clock_in, 'clock_out', v_before.clock_out),
      jsonb_build_object('clock_in', v_after.clock_in, 'clock_out', v_after.clock_out));
  return v_after;
end;
$$;

revoke all on function public.admin_create_attendance(uuid,uuid,date,time,time,text) from public, anon, authenticated;
revoke all on function public.admin_correct_attendance(uuid,uuid,timestamptz,timestamptz,text) from public, anon, authenticated;
grant execute on function public.admin_create_attendance(uuid,uuid,date,time,time,text) to service_role;
grant execute on function public.admin_correct_attendance(uuid,uuid,timestamptz,timestamptz,text) to service_role;
