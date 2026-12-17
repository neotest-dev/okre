-- Switch attendance to manual administrative entry and remove the kiosk/PIN
-- flow entirely. This migration is destructive for devices, PIN hashes and
-- their audit columns; existing attendance/payment rows are preserved.
-- Run manually after 011, only after reviewing the SQL.

-- 1. Drop kiosk-related functions before removing their tables/columns.
drop function if exists public.attendance_identify(text, text);
drop function if exists public.attendance_punch(text, text, text);
drop function if exists public.admin_authorize_device(uuid, text, text);
drop function if exists public.admin_delete_device(uuid, uuid, text);
drop function if exists public.mark_missed_attendance();
drop function if exists public.admin_create_employee(uuid, text, text, date, text);
drop function if exists public.admin_update_employee(uuid, uuid, text, text, boolean, date, text);

-- 2. Remove device/PIN tables and the columns that linked attendance/audit to them.
alter table public.attendance drop column if exists device_id;
alter table public.audit_logs drop column if exists device_id;
drop table if exists public.device_pin_attempts;
drop table if exists public.employee_pin_credentials;
drop table if exists public.authorized_devices;

-- 3. Allow shifts entered by the administrator and make that the default.
alter table public.attendance drop constraint if exists attendance_source_check;
alter table public.attendance add constraint attendance_source_check
  check (source in ('kiosk', 'admin_correction', 'automatic_missed', 'admin_manual'));
alter table public.attendance alter column source set default 'admin_manual';

-- 4. Recreate employee functions without PINs.
create or replace function public.admin_create_employee(
  p_actor uuid,
  p_full_name text,
  p_role text,
  p_hired_on date
) returns public.employees
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_employee public.employees;
begin
  perform public.assert_active_admin(p_actor);
  if length(trim(coalesce(p_full_name, ''))) < 2 or length(trim(p_full_name)) > 120
    or length(trim(coalesce(p_role, ''))) < 2 or length(trim(p_role)) > 80 then
    raise exception 'invalid_employee';
  end if;
  insert into public.employees(full_name, role, hired_on)
    values (
      trim(p_full_name),
      trim(p_role),
      coalesce(p_hired_on, (now() at time zone 'America/Lima')::date)
    )
    returning * into v_employee;
  insert into public.audit_logs(actor_id, action, entity_type, entity_id, after_data)
    values (
      p_actor,
      'employee.created',
      'employee',
      v_employee.id::text,
      jsonb_build_object(
        'full_name', v_employee.full_name,
        'role', v_employee.role,
        'active', v_employee.active,
        'hired_on', v_employee.hired_on
      )
    );
  return v_employee;
end;
$$;

create or replace function public.admin_update_employee(
  p_actor uuid,
  p_employee_id uuid,
  p_full_name text,
  p_role text,
  p_active boolean,
  p_hired_on date
) returns public.employees
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_before public.employees;
  v_after public.employees;
begin
  perform public.assert_active_admin(p_actor);
  select * into v_before from public.employees where id = p_employee_id for update;
  if not found then raise exception 'employee_not_found'; end if;
  if length(trim(coalesce(p_full_name, ''))) < 2 or length(trim(p_full_name)) > 120
    or length(trim(coalesce(p_role, ''))) < 2 or length(trim(p_role)) > 80 then
    raise exception 'invalid_employee';
  end if;
  update public.employees
    set full_name = trim(p_full_name),
      role = trim(p_role),
      active = p_active,
      hired_on = coalesce(p_hired_on, v_before.hired_on),
      updated_at = now()
    where id = p_employee_id
    returning * into v_after;
  insert into public.audit_logs(actor_id, action, entity_type, entity_id, before_data, after_data)
    values (
      p_actor,
      'employee.updated',
      'employee',
      p_employee_id::text,
      jsonb_build_object(
        'full_name', v_before.full_name,
        'role', v_before.role,
        'active', v_before.active,
        'hired_on', v_before.hired_on
      ),
      jsonb_build_object(
        'full_name', v_after.full_name,
        'role', v_after.role,
        'active', v_after.active,
        'hired_on', v_after.hired_on
      )
    );
  return v_after;
end;
$$;

-- 5. Manual shift creation (notebook replacement). The administrator chooses
-- the worker, date and both times. If the exit time is earlier than the entry
-- time, the shift is assumed to end on the following day (night shifts).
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

  v_clock_in := (p_work_date + p_clock_in) at time zone 'America/Lima';
  v_clock_out := (p_work_date + p_clock_out) at time zone 'America/Lima';
  if v_clock_out <= v_clock_in then v_clock_out := v_clock_out + interval '1 day'; end if;
  if v_clock_out - v_clock_in > interval '24 hours' then raise exception 'invalid_shift'; end if;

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
        'clock_in', v_clock_in,
        'clock_out', v_clock_out,
        'source', 'admin_manual'
      )
    );
  return v_shift;
end;
$$;

revoke all on function public.admin_create_employee(uuid,text,text,date) from public, anon, authenticated;
revoke all on function public.admin_update_employee(uuid,uuid,text,text,boolean,date) from public, anon, authenticated;
revoke all on function public.admin_create_attendance(uuid,uuid,date,time,time,text) from public, anon, authenticated;
grant execute on function public.admin_create_employee(uuid,text,text,date) to service_role;
grant execute on function public.admin_update_employee(uuid,uuid,text,text,boolean,date) to service_role;
grant execute on function public.admin_create_attendance(uuid,uuid,date,time,time,text) to service_role;
