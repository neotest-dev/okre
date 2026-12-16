-- Weekly day-off per employee (0 = Sunday ... 6 = Saturday, Lima time) and
-- a global attendance tracking start date. Days before tracking_start or on a
-- configured day off are not listed as missing. Run manually after reviewing,
-- following prior migrations.

alter table public.employees
  add column if not exists day_off_weekdays integer[] not null default '{}';

alter table public.employees
  drop constraint if exists employees_day_off_weekdays_check;
alter table public.employees
  add constraint employees_day_off_weekdays_check
  check (day_off_weekdays <@ ARRAY[0, 1, 2, 3, 4, 5, 6]);

create table if not exists public.attendance_settings (
  id boolean primary key default true check (id),
  tracking_start date,
  updated_by uuid references public.admin_users(user_id),
  updated_at timestamptz not null default now()
);

insert into public.attendance_settings(id) values (true) on conflict (id) do nothing;

alter table public.attendance_settings enable row level security;
revoke all on public.attendance_settings from public, anon, authenticated;
grant all on public.attendance_settings to service_role;

create or replace function public.admin_set_employee_day_off(
  p_actor uuid,
  p_employee_id uuid,
  p_day_off_weekdays integer[]
) returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_employee public.employees;
  v_days integer[];
begin
  perform public.assert_active_admin(p_actor);
  select coalesce(array_agg(distinct d order by d), '{}'::integer[])
    into v_days
    from unnest(coalesce(p_day_off_weekdays, '{}'::integer[])) d;
  if exists (select 1 from unnest(v_days) d where d < 0 or d > 6) then
    raise exception 'invalid_day_off_weekdays';
  end if;
  select * into v_employee from public.employees where id = p_employee_id for update;
  if not found then raise exception 'employee_not_found'; end if;
  update public.employees
    set day_off_weekdays = v_days, updated_at = now()
    where id = p_employee_id;
  insert into public.audit_logs(actor_id, action, entity_type, entity_id, before_data, after_data)
    values (
      p_actor,
      'employee.day_off_changed',
      'employee',
      p_employee_id::text,
      jsonb_build_object('day_off_weekdays', v_employee.day_off_weekdays),
      jsonb_build_object('day_off_weekdays', v_days)
    );
  return jsonb_build_object('ok', true, 'day_off_weekdays', v_days);
end;
$$;

revoke all on function public.admin_set_employee_day_off(uuid,uuid,integer[]) from public, anon, authenticated;
grant execute on function public.admin_set_employee_day_off(uuid,uuid,integer[]) to service_role;

create or replace function public.admin_set_attendance_tracking_start(
  p_actor uuid,
  p_start date
) returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_before public.attendance_settings;
  v_after public.attendance_settings;
begin
  perform public.assert_active_admin(p_actor);
  select * into v_before from public.attendance_settings where id = true for update;
  insert into public.attendance_settings(id, tracking_start, updated_by, updated_at)
    values (true, p_start, p_actor, now())
    on conflict (id) do update set
      tracking_start = excluded.tracking_start,
      updated_by = excluded.updated_by,
      updated_at = now()
    returning * into v_after;
  insert into public.audit_logs(actor_id, action, entity_type, entity_id, before_data, after_data)
    values (
      p_actor,
      'attendance.tracking_start_changed',
      'settings',
      'attendance',
      jsonb_build_object('tracking_start', v_before.tracking_start),
      jsonb_build_object('tracking_start', v_after.tracking_start)
    );
  return jsonb_build_object('ok', true, 'tracking_start', v_after.tracking_start);
end;
$$;

revoke all on function public.admin_set_attendance_tracking_start(uuid,date) from public, anon, authenticated;
grant execute on function public.admin_set_attendance_tracking_start(uuid,date) to service_role;
