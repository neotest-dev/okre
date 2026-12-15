-- Let admins classify dates with no attendance punch without creating fake shifts.
-- Run manually after reviewing, following prior migrations.
create table if not exists public.attendance_day_status (
  id uuid primary key default gen_random_uuid(),
  employee_id uuid not null references public.employees(id) on delete cascade,
  work_date date not null,
  status text not null check (status in ('permission', 'day_off', 'absence')),
  note text check (note is null or length(note) <= 1000),
  updated_by uuid not null references public.admin_users(user_id),
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  unique (employee_id, work_date)
);

create index if not exists attendance_day_status_date_idx
  on public.attendance_day_status(work_date, employee_id);

alter table public.attendance_day_status enable row level security;
revoke all on public.attendance_day_status from anon, authenticated;
grant all on public.attendance_day_status to service_role;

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
  v_day_start timestamptz;
  v_day_end timestamptz;
begin
  perform public.assert_active_admin(p_actor);
  if p_work_date is null
    or (p_status is not null and p_status not in ('permission', 'day_off', 'absence'))
    or length(coalesce(p_note, '')) > 1000 then
    raise exception 'invalid_attendance_day_status';
  end if;

  select * into v_employee from public.employees
    where id = p_employee_id for update;
  if not found then raise exception 'employee_not_found'; end if;

  v_day_start := p_work_date::timestamp at time zone 'America/Lima';
  v_day_end := (p_work_date + 1)::timestamp at time zone 'America/Lima';
  if exists (
    select 1 from public.attendance a
    where a.employee_id = p_employee_id
      and a.clock_in < v_day_end
      and (a.clock_out is null or a.clock_out > v_day_start)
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
    values (p_employee_id, p_work_date, p_status, nullif(trim(p_note), ''), p_actor, now())
    on conflict(employee_id, work_date) do update set
      status = excluded.status,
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

revoke all on function public.admin_set_attendance_day_status(uuid,uuid,date,text,text) from public, anon, authenticated;
grant execute on function public.admin_set_attendance_day_status(uuid,uuid,date,text,text) to service_role;
