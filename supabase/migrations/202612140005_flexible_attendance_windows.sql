-- Allow entry and exit at any time inside the configured shift window and
-- support PIN identity verification before the worker selects an action.
-- Run manually after reviewing, following prior migrations.

create or replace function public.attendance_identify(p_device_token text, p_pin text)
returns jsonb
language plpgsql
security definer
set search_path = 'pg_catalog, public, extensions'
as $$
declare
  v_device public.authorized_devices;
  v_employee public.employees;
  v_now timestamptz := clock_timestamp();
  v_failed integer;
begin
  if p_pin !~ '^\d{6}$' then
    return jsonb_build_object('ok', false, 'code', 'invalid_request');
  end if;

  select * into v_device from public.authorized_devices
    where token_hash = encode(extensions.digest(p_device_token, 'sha256'), 'hex')
      and revoked_at is null
    for update;
  if not found then return jsonb_build_object('ok', false, 'code', 'device_not_authorized'); end if;

  delete from public.device_pin_attempts where attempted_at < v_now - interval '1 day';
  select count(*) into v_failed from public.device_pin_attempts
    where device_id = v_device.id and not succeeded and attempted_at > v_now - interval '15 minutes';
  if v_failed >= 5 then return jsonb_build_object('ok', false, 'code', 'rate_limited'); end if;

  select e.* into v_employee from public.employees e
    join public.employee_pin_credentials c on c.employee_id = e.id
    where c.pin_hash = extensions.crypt(p_pin, c.pin_hash)
      and (e.active or exists (
        select 1 from public.attendance a where a.employee_id = e.id and a.clock_out is null
      ))
    limit 1;
  if not found then
    insert into public.device_pin_attempts(device_id, succeeded) values (v_device.id, false);
    return jsonb_build_object('ok', false, 'code', 'invalid_pin');
  end if;

  insert into public.device_pin_attempts(device_id, succeeded) values (v_device.id, true);
  return jsonb_build_object('ok', true, 'name', v_employee.full_name, 'role', v_employee.role);
end;
$$;

revoke all on function public.attendance_identify(text,text) from public, anon, authenticated;
grant execute on function public.attendance_identify(text,text) to service_role;

create or replace function public.attendance_punch(p_device_token text, p_pin text, p_action text)
returns jsonb
language plpgsql
security definer
set search_path = 'pg_catalog, public, extensions'
as $$
declare
  v_device public.authorized_devices;
  v_employee public.employees;
  v_shift public.attendance;
  v_now timestamptz := clock_timestamp();
  v_local_time time;
  v_failed integer;
  v_is_day_shift boolean;
begin
  if p_action not in ('in', 'out') or p_pin !~ '^\d{6}$' then
    return jsonb_build_object('ok', false, 'code', 'invalid_request');
  end if;
  select * into v_device from public.authorized_devices
    where token_hash = encode(extensions.digest(p_device_token, 'sha256'), 'hex')
      and revoked_at is null
    for update;
  if not found then return jsonb_build_object('ok', false, 'code', 'device_not_authorized'); end if;

  delete from public.device_pin_attempts where attempted_at < v_now - interval '1 day';
  select count(*) into v_failed from public.device_pin_attempts
    where device_id = v_device.id and not succeeded and attempted_at > v_now - interval '15 minutes';
  if v_failed >= 5 then return jsonb_build_object('ok', false, 'code', 'rate_limited'); end if;

  select e.* into v_employee from public.employees e
    join public.employee_pin_credentials c on c.employee_id = e.id
    where c.pin_hash = extensions.crypt(p_pin, c.pin_hash)
      and (e.active or (p_action = 'out' and exists (
        select 1 from public.attendance a where a.employee_id = e.id and a.clock_out is null
      )))
    limit 1;
  if not found then
    insert into public.device_pin_attempts(device_id, succeeded) values (v_device.id, false);
    return jsonb_build_object('ok', false, 'code', 'invalid_pin');
  end if;
  insert into public.device_pin_attempts(device_id, succeeded) values (v_device.id, true);
  perform 1 from public.employees where id = v_employee.id for update;
  v_local_time := (v_now at time zone 'America/Lima')::time;

  if p_action = 'in' then
    if exists (select 1 from public.attendance where employee_id = v_employee.id and clock_out is null) then
      return jsonb_build_object('ok', false, 'code', 'already_clocked_in');
    end if;

    -- Both punches can occur anywhere inside that shift's full allowed window.
    if v_local_time between time '08:00' and time '17:00' then
      v_is_day_shift := true;
    elsif v_local_time >= time '17:30' or v_local_time <= time '00:30' then
      v_is_day_shift := false;
    else
      return jsonb_build_object('ok', false, 'code', 'outside_entry_window');
    end if;

    insert into public.attendance(employee_id, clock_in, device_id)
      values (v_employee.id, v_now, v_device.id)
      returning * into v_shift;
    insert into public.audit_logs(device_id, action, entity_type, entity_id, after_data)
      values (v_device.id, 'attendance.clock_in', 'attendance', v_shift.id::text,
        jsonb_build_object('employee_id', v_employee.id, 'at', v_now,
          'shift', case when v_is_day_shift then 'day' else 'night' end));
    return jsonb_build_object('ok', true, 'action', 'in', 'name', v_employee.full_name,
      'role', v_employee.role, 'at', v_now,
      'shift', case when v_is_day_shift then 'day' else 'night' end);
  end if;

  select * into v_shift from public.attendance
    where employee_id = v_employee.id and clock_out is null
    order by clock_in desc limit 1 for update;
  if not found then return jsonb_build_object('ok', false, 'code', 'no_open_shift'); end if;

  v_local_time := (v_shift.clock_in at time zone 'America/Lima')::time;
  if v_local_time between time '08:00' and time '17:00' then
    v_is_day_shift := true;
  elsif v_local_time >= time '17:30' or v_local_time <= time '00:30' then
    v_is_day_shift := false;
  else
    return jsonb_build_object('ok', false, 'code', 'invalid_shift_start');
  end if;

  v_local_time := (v_now at time zone 'America/Lima')::time;
  if (v_is_day_shift and v_local_time not between time '08:00' and time '17:00')
    or (not v_is_day_shift and not (v_local_time >= time '17:30' or v_local_time <= time '00:30')) then
    return jsonb_build_object('ok', false, 'code', 'outside_exit_window');
  end if;

  update public.attendance set clock_out = v_now, updated_at = v_now
    where id = v_shift.id returning * into v_shift;
  insert into public.audit_logs(device_id, action, entity_type, entity_id, after_data)
    values (v_device.id, 'attendance.clock_out', 'attendance', v_shift.id::text,
      jsonb_build_object('employee_id', v_employee.id, 'at', v_now,
        'shift', case when v_is_day_shift then 'day' else 'night' end));
  return jsonb_build_object('ok', true, 'action', 'out', 'name', v_employee.full_name,
    'role', v_employee.role, 'at', v_now,
    'shift', case when v_is_day_shift then 'day' else 'night' end,
    'hours', extract(epoch from (v_now - v_shift.clock_in)) / 3600.0);
end;
$$;

revoke all on function public.attendance_punch(text,text,text) from public, anon, authenticated;
grant execute on function public.attendance_punch(text,text,text) to service_role;
