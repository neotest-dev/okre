-- OKRE attendance MVP. Run manually in the Supabase SQL Editor only after review.
create extension if not exists pgcrypto with schema extensions;

create table if not exists public.admin_users (
  user_id uuid primary key references auth.users(id) on delete cascade,
  full_name text not null,
  active boolean not null default true,
  created_at timestamptz not null default now()
);

create table if not exists public.employees (
  id uuid primary key default gen_random_uuid(),
  full_name text not null check (length(trim(full_name)) between 2 and 120),
  role text not null check (length(trim(role)) between 2 and 80),
  active boolean not null default true,
  hired_on date not null default (now() at time zone 'America/Lima')::date,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);

-- PIN hashes are deliberately isolated from the employee directory and never
-- granted to browser roles. pgcrypto bcrypt hashes are compared in SQL only.
create table if not exists public.employee_pin_credentials (
  employee_id uuid primary key references public.employees(id) on delete cascade,
  pin_hash text not null,
  updated_at timestamptz not null default now()
);

create table if not exists public.authorized_devices (
  id uuid primary key default gen_random_uuid(),
  label text not null check (length(trim(label)) between 2 and 100),
  token_hash text not null unique,
  created_by uuid not null references public.admin_users(user_id),
  created_at timestamptz not null default now(),
  revoked_at timestamptz
);

create table if not exists public.attendance (
  id uuid primary key default gen_random_uuid(),
  employee_id uuid not null references public.employees(id),
  clock_in timestamptz not null,
  clock_out timestamptz,
  device_id uuid references public.authorized_devices(id),
  source text not null default 'kiosk' check (source in ('kiosk', 'admin_correction')),
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  check (clock_out is null or clock_out > clock_in)
);

-- Multiple completed shifts per day are allowed; only one open shift per worker.
create unique index if not exists attendance_one_open_shift_per_employee
  on public.attendance(employee_id) where clock_out is null;
create index if not exists attendance_clock_in_idx on public.attendance(clock_in desc);
create index if not exists attendance_employee_clock_in_idx on public.attendance(employee_id, clock_in desc);
create index if not exists attendance_device_clock_in_idx on public.attendance(device_id, clock_in desc);

create table if not exists public.payment_status (
  id uuid primary key default gen_random_uuid(),
  employee_id uuid not null references public.employees(id),
  period_start date not null,
  period_end date not null,
  status text not null check (status in ('paid', 'pending')),
  paid_at timestamptz,
  note text check (note is null or length(note) <= 1000),
  updated_by uuid not null references public.admin_users(user_id),
  updated_at timestamptz not null default now(),
  check (period_end >= period_start),
  check ((status = 'paid' and paid_at is not null) or (status = 'pending' and paid_at is null)),
  unique (employee_id, period_start, period_end)
);

create table if not exists public.audit_logs (
  id bigint generated always as identity primary key,
  actor_id uuid references public.admin_users(user_id),
  device_id uuid references public.authorized_devices(id),
  action text not null,
  entity_type text not null,
  entity_id text,
  reason text,
  before_data jsonb,
  after_data jsonb,
  created_at timestamptz not null default now()
);
create index if not exists audit_logs_created_at_idx on public.audit_logs(created_at desc);
create index if not exists audit_logs_entity_idx on public.audit_logs(entity_type, entity_id);

-- Persisted rate limiting works across Vercel serverless instances.
create table if not exists public.device_pin_attempts (
  id bigint generated always as identity primary key,
  device_id uuid not null references public.authorized_devices(id) on delete cascade,
  attempted_at timestamptz not null default now(),
  succeeded boolean not null
);
create index if not exists device_pin_attempts_recent_idx on public.device_pin_attempts(device_id, attempted_at desc);

create or replace function public.is_active_admin()
returns boolean
language sql stable security definer
set search_path = ''
as $$
  select exists (
    select 1 from public.admin_users a
    where a.user_id = (select auth.uid()) and a.active
  );
$$;
revoke all on function public.is_active_admin() from public, anon;
grant execute on function public.is_active_admin() to authenticated, service_role;

alter table public.admin_users enable row level security;
alter table public.employees enable row level security;
alter table public.employee_pin_credentials enable row level security;
alter table public.authorized_devices enable row level security;
alter table public.attendance enable row level security;
alter table public.payment_status enable row level security;
alter table public.audit_logs enable row level security;
alter table public.device_pin_attempts enable row level security;

drop policy if exists admin_users_read_self on public.admin_users;
create policy admin_users_read_self on public.admin_users for select to authenticated using (user_id = (select auth.uid()));
drop policy if exists employees_admin_only on public.employees;
create policy employees_admin_only on public.employees for all to authenticated using ((select public.is_active_admin())) with check ((select public.is_active_admin()));
drop policy if exists attendance_admin_only on public.attendance;
create policy attendance_admin_only on public.attendance for all to authenticated using ((select public.is_active_admin())) with check ((select public.is_active_admin()));
drop policy if exists devices_admin_only on public.authorized_devices;
create policy devices_admin_only on public.authorized_devices for all to authenticated using ((select public.is_active_admin())) with check ((select public.is_active_admin()));
drop policy if exists payments_admin_only on public.payment_status;
create policy payments_admin_only on public.payment_status for all to authenticated using ((select public.is_active_admin())) with check ((select public.is_active_admin()));
drop policy if exists audit_admin_read on public.audit_logs;
create policy audit_admin_read on public.audit_logs for select to authenticated using ((select public.is_active_admin()));

-- The app accesses data through authenticated server endpoints. Browser roles
-- receive read-only admin access where useful; all writes go through audited
-- server RPCs. PINs, device hashes, and failed-attempt records are never readable.
revoke all on public.admin_users, public.employees, public.employee_pin_credentials,
  public.authorized_devices, public.attendance, public.payment_status,
  public.audit_logs, public.device_pin_attempts from anon, authenticated;
grant select on public.admin_users, public.employees, public.attendance,
  public.payment_status, public.audit_logs to authenticated;
grant all on public.admin_users, public.employees, public.employee_pin_credentials,
  public.authorized_devices, public.attendance, public.payment_status,
  public.audit_logs, public.device_pin_attempts to service_role;
grant usage, select on all sequences in schema public to service_role;

create or replace function public.assert_active_admin(p_actor uuid)
returns void language plpgsql security definer set search_path = '' as $$
begin
  if not exists (select 1 from public.admin_users a where a.user_id = p_actor and a.active) then
    raise exception 'admin_required' using errcode = '42501';
  end if;
end;
$$;
revoke all on function public.assert_active_admin(uuid) from public, anon, authenticated;
grant execute on function public.assert_active_admin(uuid) to service_role;

create or replace function public.admin_create_employee(
  p_actor uuid, p_full_name text, p_role text, p_hired_on date, p_pin text
) returns public.employees
language plpgsql security definer set search_path = 'pg_catalog, public, extensions' as $$
declare v_employee public.employees;
begin
  perform public.assert_active_admin(p_actor);
  if p_pin !~ '^\d{6}$' then raise exception 'pin_must_be_six_digits'; end if;
  if exists (select 1 from public.employee_pin_credentials c
    where c.pin_hash = extensions.crypt(p_pin, c.pin_hash)) then
    raise exception 'pin_already_in_use';
  end if;
  insert into public.employees(full_name, role, hired_on)
    values (trim(p_full_name), trim(p_role), coalesce(p_hired_on, (now() at time zone 'America/Lima')::date))
    returning * into v_employee;
  insert into public.employee_pin_credentials(employee_id, pin_hash)
    values (v_employee.id, extensions.crypt(p_pin, extensions.gen_salt('bf', 12)));
  insert into public.audit_logs(actor_id, action, entity_type, entity_id, after_data)
    values (p_actor, 'employee.created', 'employee', v_employee.id::text,
      jsonb_build_object('full_name', v_employee.full_name, 'role', v_employee.role, 'active', v_employee.active));
  return v_employee;
end;
$$;

create or replace function public.admin_update_employee(
  p_actor uuid, p_employee_id uuid, p_full_name text, p_role text,
  p_active boolean, p_hired_on date, p_new_pin text default null
) returns public.employees
language plpgsql security definer set search_path = 'pg_catalog, public, extensions' as $$
declare v_before public.employees; v_after public.employees;
begin
  perform public.assert_active_admin(p_actor);
  select * into v_before from public.employees where id = p_employee_id for update;
  if not found then raise exception 'employee_not_found'; end if;
  if p_new_pin is not null then
    if p_new_pin !~ '^\d{6}$' then raise exception 'pin_must_be_six_digits'; end if;
    if exists (select 1 from public.employee_pin_credentials c
      where c.employee_id <> p_employee_id and c.pin_hash = extensions.crypt(p_new_pin, c.pin_hash)) then
      raise exception 'pin_already_in_use';
    end if;
    insert into public.employee_pin_credentials(employee_id, pin_hash, updated_at)
      values (p_employee_id, extensions.crypt(p_new_pin, extensions.gen_salt('bf', 12)), now())
      on conflict(employee_id) do update set pin_hash = excluded.pin_hash, updated_at = now();
  end if;
  update public.employees set full_name = trim(p_full_name), role = trim(p_role), active = p_active,
    hired_on = p_hired_on, updated_at = now() where id = p_employee_id returning * into v_after;
  insert into public.audit_logs(actor_id, action, entity_type, entity_id, before_data, after_data)
    values (p_actor, 'employee.updated', 'employee', p_employee_id::text,
      jsonb_build_object('full_name', v_before.full_name, 'role', v_before.role, 'active', v_before.active, 'hired_on', v_before.hired_on),
      jsonb_build_object('full_name', v_after.full_name, 'role', v_after.role, 'active', v_after.active, 'hired_on', v_after.hired_on,
        'pin_changed', p_new_pin is not null));
  return v_after;
end;
$$;

create or replace function public.admin_authorize_device(p_actor uuid, p_label text, p_token_hash text)
returns public.authorized_devices
language plpgsql security definer set search_path = '' as $$
declare v_device public.authorized_devices;
begin
  perform public.assert_active_admin(p_actor);
  insert into public.authorized_devices(label, token_hash, created_by)
    values (trim(p_label), p_token_hash, p_actor) returning * into v_device;
  insert into public.audit_logs(actor_id, action, entity_type, entity_id, after_data)
    values (p_actor, 'device.authorized', 'device', v_device.id::text, jsonb_build_object('label', v_device.label));
  return v_device;
end;
$$;

create or replace function public.attendance_punch(p_device_token text, p_pin text, p_action text)
returns jsonb language plpgsql security definer set search_path = 'pg_catalog, public, extensions' as $$
declare v_device public.authorized_devices; v_employee public.employees; v_shift public.attendance;
  v_now timestamptz := clock_timestamp(); v_failed integer;
begin
  if p_action not in ('in', 'out') or p_pin !~ '^\d{6}$' then
    return jsonb_build_object('ok', false, 'code', 'invalid_request');
  end if;
  select * into v_device from public.authorized_devices
    where token_hash = encode(extensions.digest(p_device_token, 'sha256'), 'hex') and revoked_at is null for update;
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

  if p_action = 'in' then
    if exists (select 1 from public.attendance where employee_id = v_employee.id and clock_out is null) then
      return jsonb_build_object('ok', false, 'code', 'already_clocked_in');
    end if;
    insert into public.attendance(employee_id, clock_in, device_id) values (v_employee.id, v_now, v_device.id)
      returning * into v_shift;
    insert into public.audit_logs(device_id, action, entity_type, entity_id, after_data)
      values (v_device.id, 'attendance.clock_in', 'attendance', v_shift.id::text,
        jsonb_build_object('employee_id', v_employee.id, 'at', v_now));
    return jsonb_build_object('ok', true, 'action', 'in', 'name', v_employee.full_name, 'role', v_employee.role, 'at', v_now);
  else
    select * into v_shift from public.attendance where employee_id = v_employee.id and clock_out is null
      order by clock_in desc limit 1 for update;
    if not found then return jsonb_build_object('ok', false, 'code', 'no_open_shift'); end if;
    update public.attendance set clock_out = v_now, updated_at = v_now where id = v_shift.id returning * into v_shift;
    insert into public.audit_logs(device_id, action, entity_type, entity_id, after_data)
      values (v_device.id, 'attendance.clock_out', 'attendance', v_shift.id::text,
        jsonb_build_object('employee_id', v_employee.id, 'at', v_now));
    return jsonb_build_object('ok', true, 'action', 'out', 'name', v_employee.full_name, 'role', v_employee.role, 'at', v_now,
      'hours', extract(epoch from (v_now - v_shift.clock_in)) / 3600.0);
  end if;
end;
$$;

create or replace function public.admin_correct_attendance(
  p_actor uuid, p_attendance_id uuid, p_clock_in timestamptz, p_clock_out timestamptz, p_reason text
) returns public.attendance language plpgsql security definer set search_path = '' as $$
declare v_before public.attendance; v_after public.attendance;
begin
  perform public.assert_active_admin(p_actor);
  if length(trim(coalesce(p_reason, ''))) < 3 then raise exception 'correction_reason_required'; end if;
  select * into v_before from public.attendance where id = p_attendance_id for update;
  if not found then raise exception 'attendance_not_found'; end if;
  if p_clock_in is null or (p_clock_out is not null and p_clock_out <= p_clock_in) then raise exception 'invalid_times'; end if;
  update public.attendance set clock_in = p_clock_in, clock_out = p_clock_out,
    source = 'admin_correction', updated_at = now() where id = p_attendance_id returning * into v_after;
  insert into public.audit_logs(actor_id, action, entity_type, entity_id, reason, before_data, after_data)
    values (p_actor, 'attendance.corrected', 'attendance', p_attendance_id::text, trim(p_reason),
      jsonb_build_object('clock_in', v_before.clock_in, 'clock_out', v_before.clock_out),
      jsonb_build_object('clock_in', v_after.clock_in, 'clock_out', v_after.clock_out));
  return v_after;
end;
$$;

create or replace function public.admin_upsert_payment(
  p_actor uuid, p_employee_id uuid, p_period_start date, p_period_end date, p_status text, p_note text
) returns public.payment_status language plpgsql security definer set search_path = '' as $$
declare v_payment public.payment_status;
begin
  perform public.assert_active_admin(p_actor);
  if p_period_end < p_period_start or p_status not in ('paid', 'pending') then raise exception 'invalid_payment_period'; end if;
  insert into public.payment_status(employee_id, period_start, period_end, status, paid_at, note, updated_by, updated_at)
    values (p_employee_id, p_period_start, p_period_end, p_status,
      case when p_status = 'paid' then now() else null end, nullif(trim(p_note), ''), p_actor, now())
    on conflict(employee_id, period_start, period_end) do update set status = excluded.status,
      paid_at = excluded.paid_at, note = excluded.note, updated_by = excluded.updated_by, updated_at = now()
    returning * into v_payment;
  insert into public.audit_logs(actor_id, action, entity_type, entity_id, after_data)
    values (p_actor, 'payment.status_changed', 'payment', v_payment.id::text,
      jsonb_build_object('employee_id', p_employee_id, 'period_start', p_period_start, 'period_end', p_period_end,
        'status', p_status, 'paid_at', v_payment.paid_at));
  return v_payment;
end;
$$;

revoke all on function public.admin_create_employee(uuid,text,text,date,text) from public, anon, authenticated;
revoke all on function public.admin_update_employee(uuid,uuid,text,text,boolean,date,text) from public, anon, authenticated;
revoke all on function public.admin_authorize_device(uuid,text,text) from public, anon, authenticated;
revoke all on function public.attendance_punch(text,text,text) from public, anon, authenticated;
revoke all on function public.admin_correct_attendance(uuid,uuid,timestamptz,timestamptz,text) from public, anon, authenticated;
revoke all on function public.admin_upsert_payment(uuid,uuid,date,date,text,text) from public, anon, authenticated;
grant execute on function public.admin_create_employee(uuid,text,text,date,text) to service_role;
grant execute on function public.admin_update_employee(uuid,uuid,text,text,boolean,date,text) to service_role;
grant execute on function public.admin_authorize_device(uuid,text,text) to service_role;
grant execute on function public.attendance_punch(text,text,text) to service_role;
grant execute on function public.admin_correct_attendance(uuid,uuid,timestamptz,timestamptz,text) to service_role;
grant execute on function public.admin_upsert_payment(uuid,uuid,date,date,text,text) to service_role;

-- Bootstrap the first administrator separately after creating their Auth user.
-- See supabase/README.md; do not apply this placeholder statement as-is.
