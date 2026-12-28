-- Additive payroll module. Existing attendance and payment tables stay intact.
alter table public.employees
  add column if not exists work_shift text not null default 'both'
    check (work_shift in ('morning', 'night', 'both')),
  add column if not exists pay_mode text not null default 'turn'
    check (pay_mode in ('turn', 'fixed', 'hourly')),
  add column if not exists monthly_salary numeric(12,2) not null default 0
    check (monthly_salary >= 0),
  add column if not exists mesero_weekly_goal boolean not null default true;

update public.employees
set monthly_salary = case
      when role = 'Cocinero' then 3000
      when role in ('Ayudante de cocina', 'Cajero') then 1200
      when role = 'Mesero' then 1200
      else monthly_salary
    end,
    pay_mode = case when role = 'Mesero' then 'hourly' else pay_mode end
where monthly_salary = 0;

create table if not exists public.payroll_day_entries (
  id uuid primary key default gen_random_uuid(),
  employee_id uuid not null references public.employees(id),
  work_date date not null,
  shift text not null check (shift in ('morning', 'night', 'all')),
  status text not null check (status in ('worked', 'absence', 'rest', 'non_working')),
  reason text check (reason is null or length(reason) <= 1000),
  updated_by uuid not null references public.admin_users(user_id),
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  unique (employee_id, work_date, shift),
  check (status <> 'absence' or length(trim(coalesce(reason, ''))) >= 1)
);
create index if not exists payroll_day_entries_date_idx on public.payroll_day_entries(work_date, employee_id);

create table if not exists public.payroll_transactions (
  id uuid primary key default gen_random_uuid(),
  employee_id uuid not null references public.employees(id),
  period_start date not null,
  period_end date not null,
  occurred_on date not null,
  kind text not null check (kind in ('payment', 'advance')),
  amount numeric(12,2) not null check (amount > 0),
  note text check (note is null or length(note) <= 1000),
  created_by uuid not null references public.admin_users(user_id),
  created_at timestamptz not null default now(),
  check (period_end >= period_start),
  check (occurred_on >= period_start and occurred_on <= period_end)
);
create index if not exists payroll_transactions_period_idx on public.payroll_transactions(period_start, period_end, employee_id);

create table if not exists public.payroll_holidays (
  id uuid primary key default gen_random_uuid(),
  holiday_date date not null,
  shift text not null check (shift in ('morning', 'night', 'all')),
  name text not null check (length(trim(name)) between 1 and 120),
  created_by uuid not null references public.admin_users(user_id),
  created_at timestamptz not null default now(),
  unique (holiday_date, shift)
);

create table if not exists public.payroll_period_closures (
  period_start date primary key,
  period_end date not null,
  snapshot jsonb not null,
  closed_by uuid not null references public.admin_users(user_id),
  closed_at timestamptz not null default now(),
  check (period_end >= period_start)
);

alter table public.payroll_day_entries enable row level security;
alter table public.payroll_transactions enable row level security;
alter table public.payroll_holidays enable row level security;
alter table public.payroll_period_closures enable row level security;
revoke all on public.payroll_day_entries, public.payroll_transactions, public.payroll_holidays,
  public.payroll_period_closures from anon, authenticated;
grant all on public.payroll_day_entries, public.payroll_transactions, public.payroll_holidays,
  public.payroll_period_closures to service_role;

create or replace function public.admin_payroll_save_employee(
  p_actor uuid, p_employee_id uuid, p_full_name text, p_role text, p_hired_on date,
  p_active boolean, p_work_shift text, p_pay_mode text, p_monthly_salary numeric,
  p_mesero_weekly_goal boolean, p_day_off_weekdays integer[]
) returns public.employees
language plpgsql security definer set search_path = '' as $$
declare v_employee public.employees; v_before public.employees;
begin
  perform public.assert_active_admin(p_actor);
  if length(trim(coalesce(p_full_name, ''))) not between 2 and 120 or p_hired_on is null
    or p_role not in ('Cocinero','Ayudante de cocina','Cajero','Mesero','Otros')
    or p_work_shift not in ('morning','night','both')
    or p_pay_mode not in ('turn','fixed','hourly') or p_monthly_salary < 0
    or (p_role = 'Mesero' and p_pay_mode <> 'hourly')
    or (p_role <> 'Mesero' and p_pay_mode = 'hourly')
    or exists (select 1 from unnest(coalesce(p_day_off_weekdays, '{}')) as days(day) where day < 0 or day > 6) then
    raise exception 'invalid_payroll_employee';
  end if;
  if p_employee_id is null then
    insert into public.employees(full_name, role, hired_on, active, work_shift, pay_mode, monthly_salary,
      mesero_weekly_goal, day_off_weekdays)
    values (trim(p_full_name), p_role, p_hired_on, coalesce(p_active,true), p_work_shift, p_pay_mode,
      p_monthly_salary, coalesce(p_mesero_weekly_goal,true), coalesce(p_day_off_weekdays,'{}'))
    returning * into v_employee;
    insert into public.audit_logs(actor_id, action, entity_type, entity_id, after_data)
      values (p_actor,'payroll.employee_created','employee',v_employee.id::text,to_jsonb(v_employee));
  else
    select * into v_before from public.employees where id=p_employee_id for update;
    if not found then raise exception 'employee_not_found'; end if;
    update public.employees set full_name=trim(p_full_name), role=p_role, hired_on=p_hired_on,
      active=coalesce(p_active,true), work_shift=p_work_shift, pay_mode=p_pay_mode,
      monthly_salary=p_monthly_salary, mesero_weekly_goal=coalesce(p_mesero_weekly_goal,true),
      day_off_weekdays=coalesce(p_day_off_weekdays,'{}'), updated_at=now()
      where id=p_employee_id returning * into v_employee;
    insert into public.audit_logs(actor_id, action, entity_type, entity_id, before_data, after_data)
      values (p_actor,'payroll.employee_updated','employee',v_employee.id::text,to_jsonb(v_before),to_jsonb(v_employee));
  end if;
  return v_employee;
end; $$;

create or replace function public.admin_payroll_set_day(
  p_actor uuid, p_employee_id uuid, p_work_date date, p_shift text, p_status text, p_reason text
) returns public.payroll_day_entries
language plpgsql security definer set search_path = '' as $$
declare v_row public.payroll_day_entries;
  v_work_shift text;
begin
  perform public.assert_active_admin(p_actor);
  if p_work_date is null or p_shift not in ('morning','night','all')
    or p_status not in ('worked','absence','rest','non_working')
    or (p_status='rest' and p_shift <> 'all')
    or (p_status='absence' and length(trim(coalesce(p_reason,'')))=0)
    or length(coalesce(p_reason,'')) > 1000 then raise exception 'invalid_payroll_day'; end if;
  if not exists (select 1 from public.employees where id=p_employee_id and p_work_date >= hired_on) then
    raise exception 'payroll_day_before_hire';
  end if;
  select work_shift into v_work_shift from public.employees where id=p_employee_id;
  if (p_shift='morning' and v_work_shift='night') or (p_shift='night' and v_work_shift='morning') then
    raise exception 'payroll_shift_not_assigned';
  end if;
  if p_shift='all' then
    delete from public.payroll_day_entries where employee_id=p_employee_id and work_date=p_work_date
      and shift in ('morning','night');
  elsif p_shift in ('morning','night') then
    insert into public.payroll_day_entries(employee_id,work_date,shift,status,reason,updated_by)
      select employee_id,work_date,case when p_shift='morning' then 'night' else 'morning' end,
        status,reason,p_actor
      from public.payroll_day_entries
      where employee_id=p_employee_id and work_date=p_work_date and shift='all' and status <> 'rest'
      on conflict(employee_id,work_date,shift) do nothing;
    delete from public.payroll_day_entries where employee_id=p_employee_id and work_date=p_work_date and shift='all';
  end if;
  insert into public.payroll_day_entries(employee_id,work_date,shift,status,reason,updated_by)
    values(p_employee_id,p_work_date,p_shift,p_status,nullif(trim(p_reason),''),p_actor)
    on conflict(employee_id,work_date,shift) do update set status=excluded.status,reason=excluded.reason,
      updated_by=excluded.updated_by,updated_at=now() returning * into v_row;
  insert into public.audit_logs(actor_id,action,entity_type,entity_id,reason,after_data)
    values(p_actor,'payroll.attendance_saved','payroll_day',v_row.id::text,v_row.reason,to_jsonb(v_row));
  return v_row;
end; $$;

create or replace function public.admin_payroll_add_transaction(
  p_actor uuid,p_employee_id uuid,p_period_start date,p_period_end date,p_occurred_on date,
  p_kind text,p_amount numeric,p_note text
) returns public.payroll_transactions
language plpgsql security definer set search_path = '' as $$
declare v_row public.payroll_transactions;
begin
  perform public.assert_active_admin(p_actor);
  if p_period_start is null or p_period_end < p_period_start or p_occurred_on not between p_period_start and p_period_end
    or p_kind not in ('payment','advance') or p_amount <= 0 or length(coalesce(p_note,'')) > 1000 then
    raise exception 'invalid_payroll_transaction'; end if;
  insert into public.payroll_transactions(employee_id,period_start,period_end,occurred_on,kind,amount,note,created_by)
    values(p_employee_id,p_period_start,p_period_end,p_occurred_on,p_kind,p_amount,nullif(trim(p_note),''),p_actor)
    returning * into v_row;
  insert into public.audit_logs(actor_id,action,entity_type,entity_id,after_data)
    values(p_actor,'payroll.transaction_created','payroll_transaction',v_row.id::text,to_jsonb(v_row));
  return v_row;
end; $$;

create or replace function public.admin_payroll_save_holiday(
  p_actor uuid,p_holiday_date date,p_shift text,p_name text
) returns public.payroll_holidays
language plpgsql security definer set search_path = '' as $$
declare v_row public.payroll_holidays;
begin
  perform public.assert_active_admin(p_actor);
  if p_holiday_date is null or p_shift not in ('morning','night','all') or length(trim(coalesce(p_name,''))) not between 1 and 120 then
    raise exception 'invalid_payroll_holiday'; end if;
  insert into public.payroll_holidays(holiday_date,shift,name,created_by)
    values(p_holiday_date,p_shift,trim(p_name),p_actor)
    on conflict(holiday_date,shift) do update set name=excluded.name,created_by=excluded.created_by returning * into v_row;
  insert into public.audit_logs(actor_id,action,entity_type,entity_id,after_data)
    values(p_actor,'payroll.holiday_saved','payroll_holiday',v_row.id::text,to_jsonb(v_row));
  return v_row;
end; $$;

create or replace function public.admin_payroll_delete_row(
  p_actor uuid,p_table text,p_row_id uuid,p_reason text
) returns void language plpgsql security definer set search_path = '' as $$
declare v_before jsonb; v_employee uuid; v_date date;
begin
  perform public.assert_active_admin(p_actor);
  if length(trim(coalesce(p_reason,''))) < 3 then raise exception 'delete_reason_required'; end if;
  if p_table='payroll_transaction' then
    delete from public.payroll_transactions as t where t.id=p_row_id returning to_jsonb(t),t.employee_id,t.occurred_on into v_before,v_employee,v_date;
  elsif p_table='payroll_holiday' then
    delete from public.payroll_holidays as h where h.id=p_row_id returning to_jsonb(h),null::uuid,h.holiday_date into v_before,v_employee,v_date;
  else raise exception 'invalid_delete_table'; end if;
  if v_before is null then raise exception 'payroll_row_not_found'; end if;
  insert into public.audit_logs(actor_id,action,entity_type,entity_id,reason,before_data)
    values(p_actor,'payroll.row_deleted',p_table,p_row_id::text,trim(p_reason),v_before);
end; $$;

create or replace function public.admin_payroll_close_period(
  p_actor uuid,p_period_start date,p_period_end date,p_snapshot jsonb
) returns public.payroll_period_closures
language plpgsql security definer set search_path = '' as $$
declare v_row public.payroll_period_closures;
begin
  perform public.assert_active_admin(p_actor);
  if p_period_end < p_period_start or p_snapshot is null then raise exception 'invalid_payroll_period'; end if;
  insert into public.payroll_period_closures(period_start,period_end,snapshot,closed_by)
    values(p_period_start,p_period_end,p_snapshot,p_actor)
    on conflict(period_start) do update set period_end=excluded.period_end,snapshot=excluded.snapshot,
      closed_by=excluded.closed_by,closed_at=now() returning * into v_row;
  insert into public.audit_logs(actor_id,action,entity_type,entity_id,after_data)
    values(p_actor,'payroll.period_closed','payroll_period',p_period_start::text,to_jsonb(v_row));
  return v_row;
end; $$;

create or replace function public.admin_payroll_save_mesero_shift(
  p_actor uuid,p_employee_id uuid,p_attendance_id uuid,p_work_date date,p_clock_in time,p_clock_out time
) returns public.attendance
language plpgsql security definer set search_path = '' as $$
declare v_row public.attendance; v_before public.attendance; v_start timestamptz; v_end timestamptz;
  v_employee public.employees;
begin
  perform public.assert_active_admin(p_actor);
  select * into v_employee from public.employees where id=p_employee_id;
  if not found or v_employee.role <> 'Mesero' then raise exception 'mesero_required'; end if;
  if p_work_date < v_employee.hired_on or p_clock_in is null or p_clock_out is null then raise exception 'invalid_mesero_shift'; end if;
  v_start := (p_work_date::timestamp + p_clock_in) at time zone 'America/Lima';
  v_end := ((p_work_date + case when p_clock_out <= p_clock_in then 1 else 0 end)::timestamp + p_clock_out) at time zone 'America/Lima';
  if v_end <= v_start or v_end - v_start > interval '18 hours' then raise exception 'invalid_mesero_shift'; end if;
  if p_attendance_id is null then
    insert into public.attendance(employee_id,clock_in,clock_out,source)
      values(p_employee_id,v_start,v_end,'admin_manual') returning * into v_row;
    insert into public.audit_logs(actor_id,action,entity_type,entity_id,after_data)
      values(p_actor,'attendance.created','attendance',v_row.id::text,jsonb_build_object('employee_id',p_employee_id,'work_date',p_work_date,'clock_in',v_start,'clock_out',v_end,'source','admin_manual'));
  else
    select * into v_before from public.attendance where id=p_attendance_id for update;
    if not found or v_before.employee_id <> p_employee_id then raise exception 'attendance_not_found'; end if;
    update public.attendance set clock_in=v_start,clock_out=v_end,source='admin_correction',updated_at=now()
      where id=p_attendance_id returning * into v_row;
    insert into public.audit_logs(actor_id,action,entity_type,entity_id,before_data,after_data)
      values(p_actor,'attendance.corrected','attendance',v_row.id::text,to_jsonb(v_before),to_jsonb(v_row));
  end if;
  return v_row;
end; $$;

revoke all on function public.admin_payroll_save_employee(uuid,uuid,text,text,date,boolean,text,text,numeric,boolean,integer[]) from public,anon,authenticated;
revoke all on function public.admin_payroll_set_day(uuid,uuid,date,text,text,text) from public,anon,authenticated;
revoke all on function public.admin_payroll_add_transaction(uuid,uuid,date,date,date,text,numeric,text) from public,anon,authenticated;
revoke all on function public.admin_payroll_save_holiday(uuid,date,text,text) from public,anon,authenticated;
revoke all on function public.admin_payroll_delete_row(uuid,text,uuid,text) from public,anon,authenticated;
revoke all on function public.admin_payroll_close_period(uuid,date,date,jsonb) from public,anon,authenticated;
revoke all on function public.admin_payroll_save_mesero_shift(uuid,uuid,uuid,date,time,time) from public,anon,authenticated;
grant execute on function public.admin_payroll_save_employee(uuid,uuid,text,text,date,boolean,text,text,numeric,boolean,integer[]) to service_role;
grant execute on function public.admin_payroll_set_day(uuid,uuid,date,text,text,text) to service_role;
grant execute on function public.admin_payroll_add_transaction(uuid,uuid,date,date,date,text,numeric,text) to service_role;
grant execute on function public.admin_payroll_save_holiday(uuid,date,text,text) to service_role;
grant execute on function public.admin_payroll_delete_row(uuid,text,uuid,text) to service_role;
grant execute on function public.admin_payroll_close_period(uuid,date,date,jsonb) to service_role;
grant execute on function public.admin_payroll_save_mesero_shift(uuid,uuid,uuid,date,time,time) to service_role;
