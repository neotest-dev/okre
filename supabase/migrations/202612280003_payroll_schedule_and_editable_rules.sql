-- Editable payroll rules and recurring weekly restaurant operating schedule.
create table if not exists public.payroll_weekly_schedule (
  effective_from date not null,
  weekday smallint not null check (weekday between 0 and 6),
  morning_open boolean not null default true,
  night_open boolean not null default true,
  updated_by uuid references public.admin_users(user_id),
  updated_at timestamptz not null default now(),
  primary key (effective_from,weekday)
);

insert into public.payroll_weekly_schedule(effective_from,weekday,morning_open,night_open)
select (now() at time zone 'America/Lima')::date,day,
  day <> 6,
  day <> 5
from generate_series(0,6) as day
on conflict(effective_from,weekday) do nothing;

alter table public.payroll_weekly_schedule enable row level security;
revoke all on public.payroll_weekly_schedule from anon, authenticated;
grant all on public.payroll_weekly_schedule to service_role;

-- Existing assistants/cashiers default to S/ 1,200 / 24 = S/ 50 per shift.
update public.employees
set monthly_salary = case when role = 'Cocinero' then 3000 else 1200 end,
    pay_mode = case when role = 'Cocinero' then 'fixed' else 'turn' end
where (role in ('Ayudante de cocina','Cajero','Cocinero') and coalesce(monthly_salary,0)=0);

create or replace function public.admin_create_employee(
  p_actor uuid,p_full_name text,p_role text,p_hired_on date
) returns public.employees language plpgsql security definer set search_path = '' as $$
declare v_employee public.employees; v_mode text; v_salary numeric;
begin
  perform public.assert_active_admin(p_actor);
  if length(trim(coalesce(p_full_name,''))) not between 2 and 120
    or p_role not in ('Cocinero','Ayudante de cocina','Cajero','Mesero','Otros') then raise exception 'invalid_employee'; end if;
  v_mode := case when p_role='Cocinero' then 'fixed' when p_role='Mesero' then 'hourly' else 'turn' end;
  v_salary := case when p_role='Cocinero' then 3000 when p_role='Mesero' then 0 else 1200 end;
  insert into public.employees(full_name,role,employment_type,hired_on,pay_mode,monthly_salary)
    values(trim(p_full_name),p_role,'fixed',coalesce(p_hired_on,(now() at time zone 'America/Lima')::date),v_mode,v_salary)
    returning * into v_employee;
  insert into public.audit_logs(actor_id,action,entity_type,entity_id,after_data)
    values(p_actor,'employee.created','employee',v_employee.id::text,to_jsonb(v_employee));
  return v_employee;
end; $$;

create or replace function public.admin_update_employee(
  p_actor uuid,p_employee_id uuid,p_full_name text,p_role text,p_active boolean,p_hired_on date
) returns public.employees language plpgsql security definer set search_path = '' as $$
declare v_before public.employees; v_after public.employees; v_role_changed boolean;
begin
  perform public.assert_active_admin(p_actor);
  select * into v_before from public.employees where id=p_employee_id for update;
  if not found then raise exception 'employee_not_found'; end if;
  if length(trim(coalesce(p_full_name,''))) not between 2 and 120
    or p_role not in ('Cocinero','Ayudante de cocina','Cajero','Mesero','Otros') then raise exception 'invalid_employee'; end if;
  v_role_changed := v_before.role <> p_role;
  update public.employees set full_name=trim(p_full_name),role=p_role,active=p_active,hired_on=coalesce(p_hired_on,v_before.hired_on),
    employment_type=case when v_role_changed then 'fixed' else employment_type end,
    pay_mode=case when v_role_changed then case when p_role='Cocinero' then 'fixed' when p_role='Mesero' then 'hourly' else 'turn' end else pay_mode end,
    monthly_salary=case when v_role_changed then case when p_role='Cocinero' then 3000 when p_role='Mesero' then 0 else 1200 end else monthly_salary end,
    updated_at=now()
    where id=p_employee_id returning * into v_after;
  insert into public.audit_logs(actor_id,action,entity_type,entity_id,before_data,after_data)
    values(p_actor,'employee.updated','employee',p_employee_id::text,to_jsonb(v_before),to_jsonb(v_after));
  return v_after;
end; $$;

drop function if exists public.admin_payroll_save_employee(uuid,uuid,text,text,text,date,boolean,text,text,numeric,boolean,integer[]);
create function public.admin_payroll_save_employee(
  p_actor uuid, p_employee_id uuid, p_full_name text, p_role text, p_employment_type text,
  p_hired_on date, p_active boolean, p_work_shift text, p_pay_mode text, p_monthly_salary numeric,
  p_mesero_weekly_goal boolean, p_day_off_weekdays integer[]
) returns public.employees
language plpgsql security definer set search_path = '' as $$
declare v_employee public.employees; v_before public.employees;
begin
  perform public.assert_active_admin(p_actor);
  if length(trim(coalesce(p_full_name, ''))) not between 2 and 120 or p_hired_on is null
    or p_role not in ('Cocinero','Ayudante de cocina','Cajero','Mesero','Otros')
    or p_employment_type not in ('fixed','occasional')
    or p_work_shift not in ('morning','night','both')
    or p_pay_mode not in ('turn','fixed','hourly') or p_monthly_salary < 0
    or (p_role = 'Cocinero' and (p_employment_type <> 'fixed' or p_pay_mode <> 'fixed'))
    or ((p_role = 'Mesero' or (p_role = 'Ayudante de cocina' and p_employment_type = 'occasional')) and p_pay_mode <> 'hourly')
    or (p_role not in ('Cocinero','Mesero') and not (p_role = 'Ayudante de cocina' and p_employment_type = 'occasional')
      and p_pay_mode not in ('turn','fixed'))
    or exists (select 1 from unnest(coalesce(p_day_off_weekdays, '{}')) as days(day) where day < 0 or day > 6) then
    raise exception 'invalid_payroll_employee';
  end if;
  if p_employee_id is null then
    insert into public.employees(full_name,role,employment_type,hired_on,active,work_shift,pay_mode,monthly_salary,mesero_weekly_goal,day_off_weekdays)
      values(trim(p_full_name),p_role,p_employment_type,p_hired_on,coalesce(p_active,true),p_work_shift,p_pay_mode,p_monthly_salary,
        coalesce(p_mesero_weekly_goal,true),coalesce(p_day_off_weekdays,'{}')) returning * into v_employee;
    insert into public.audit_logs(actor_id,action,entity_type,entity_id,after_data)
      values(p_actor,'payroll.employee_created','employee',v_employee.id::text,to_jsonb(v_employee));
  else
    select * into v_before from public.employees where id=p_employee_id for update;
    if not found then raise exception 'employee_not_found'; end if;
    update public.employees set full_name=trim(p_full_name),role=p_role,employment_type=p_employment_type,hired_on=p_hired_on,
      active=coalesce(p_active,true),work_shift=p_work_shift,pay_mode=p_pay_mode,monthly_salary=p_monthly_salary,
      mesero_weekly_goal=coalesce(p_mesero_weekly_goal,true),day_off_weekdays=coalesce(p_day_off_weekdays,'{}'),updated_at=now()
      where id=p_employee_id returning * into v_employee;
    insert into public.audit_logs(actor_id,action,entity_type,entity_id,before_data,after_data)
      values(p_actor,'payroll.employee_updated','employee',v_employee.id::text,to_jsonb(v_before),to_jsonb(v_employee));
  end if;
  return v_employee;
end; $$;

create or replace function public.admin_payroll_save_weekly_schedule(p_actor uuid,p_effective_from date,p_schedule jsonb)
returns void language plpgsql security definer set search_path = '' as $$
declare v_item jsonb; v_day integer; v_seen integer[] := '{}';
begin
  perform public.assert_active_admin(p_actor);
  if p_effective_from is null or p_schedule is null or jsonb_typeof(p_schedule) <> 'array' then
    raise exception 'invalid_payroll_schedule';
  end if;
  if jsonb_array_length(p_schedule) <> 7 then
    raise exception 'invalid_payroll_schedule';
  end if;
  for v_item in select value from jsonb_array_elements(p_schedule) loop
    if jsonb_typeof(v_item) <> 'object'
      or jsonb_typeof(v_item->'weekday') <> 'number'
      or jsonb_typeof(v_item->'morning_open') <> 'boolean'
      or jsonb_typeof(v_item->'night_open') <> 'boolean' then raise exception 'invalid_payroll_schedule'; end if;
    v_day := (v_item->>'weekday')::integer;
    if v_day < 0 or v_day > 6 or v_day = any(v_seen) then raise exception 'invalid_payroll_schedule'; end if;
    v_seen := array_append(v_seen,v_day);
    insert into public.payroll_weekly_schedule(effective_from,weekday,morning_open,night_open,updated_by,updated_at)
      values(p_effective_from,v_day,(v_item->>'morning_open')::boolean,(v_item->>'night_open')::boolean,p_actor,now())
      on conflict(effective_from,weekday) do update set morning_open=excluded.morning_open,night_open=excluded.night_open,
        updated_by=excluded.updated_by,updated_at=now();
  end loop;
  insert into public.audit_logs(actor_id,action,entity_type,entity_id,after_data)
    values(p_actor,'payroll.weekly_schedule_updated','payroll_weekly_schedule',p_effective_from::text,
      jsonb_build_object('effective_from',p_effective_from,'schedule',p_schedule));
end; $$;

create or replace function public.admin_payroll_set_day(
  p_actor uuid,p_employee_id uuid,p_work_date date,p_shift text,p_status text,p_reason text
) returns public.payroll_day_entries
language plpgsql security definer set search_path = '' as $$
declare v_row public.payroll_day_entries; v_work_shift text; v_morning boolean; v_night boolean;
begin
  perform public.assert_active_admin(p_actor);
  if p_work_date is null or p_shift not in ('morning','night','all')
    or p_status not in ('worked','absence','rest','non_working')
    or (p_status='rest' and p_shift <> 'all')
    or (p_status='absence' and length(trim(coalesce(p_reason,'')))=0)
    or length(coalesce(p_reason,'')) > 1000 then raise exception 'invalid_payroll_day'; end if;
  select work_shift into v_work_shift from public.employees where id=p_employee_id and p_work_date>=hired_on;
  if not found then raise exception 'payroll_day_before_hire'; end if;
  select morning_open,night_open into v_morning,v_night from public.payroll_weekly_schedule
    where weekday=extract(dow from p_work_date)::integer and effective_from<=p_work_date
    order by effective_from desc limit 1;
  v_morning := coalesce(v_morning,false) and v_work_shift in ('morning','both');
  v_night := coalesce(v_night,false) and v_work_shift in ('night','both');
  if (p_shift='morning' and not v_morning) or (p_shift='night' and not v_night)
    or (p_shift='all' and not (v_morning or v_night)) then raise exception 'payroll_shift_not_scheduled'; end if;
  if p_shift='all' then
    delete from public.payroll_day_entries where employee_id=p_employee_id and work_date=p_work_date and shift in ('morning','night');
  else
    if v_morning and v_night then
      insert into public.payroll_day_entries(employee_id,work_date,shift,status,reason,updated_by)
        select employee_id,work_date,case when p_shift='morning' then 'night' else 'morning' end,status,reason,p_actor
        from public.payroll_day_entries where employee_id=p_employee_id and work_date=p_work_date and shift='all' and status<>'rest'
        on conflict(employee_id,work_date,shift) do nothing;
    end if;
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

drop function if exists public.admin_payroll_save_mesero_shift(uuid,uuid,uuid,date,time,time);
create function public.admin_payroll_save_mesero_shift(
  p_actor uuid,p_employee_id uuid,p_attendance_id uuid,p_work_date date,p_shift text,p_clock_in time,p_clock_out time
) returns public.attendance language plpgsql security definer set search_path = '' as $$
declare v_row public.attendance; v_before public.attendance; v_start timestamptz; v_end timestamptz;
  v_employee public.employees; v_shift_open boolean;
begin
  perform public.assert_active_admin(p_actor);
  select * into v_employee from public.employees where id=p_employee_id;
  if not found or not (v_employee.role='Mesero'
    or (v_employee.role='Ayudante de cocina' and v_employee.employment_type='occasional')) then
    raise exception 'hourly_worker_required';
  end if;
  if p_shift not in ('morning','night') or p_work_date<v_employee.hired_on
    or p_clock_in is null or p_clock_out is null then raise exception 'invalid_hourly_shift'; end if;
  if p_shift='morning' and v_employee.work_shift not in ('morning','both') then raise exception 'payroll_shift_not_assigned'; end if;
  if p_shift='night' and v_employee.work_shift not in ('night','both') then raise exception 'payroll_shift_not_assigned'; end if;
  select case when p_shift='morning' then morning_open else night_open end into v_shift_open
    from public.payroll_weekly_schedule where weekday=extract(dow from p_work_date)::integer and effective_from<=p_work_date
    order by effective_from desc limit 1;
  if not coalesce(v_shift_open,false) then raise exception 'payroll_shift_not_scheduled'; end if;
  v_start := (p_work_date::timestamp + p_clock_in) at time zone 'America/Lima';
  v_end := ((p_work_date + case when p_clock_out<=p_clock_in then 1 else 0 end)::timestamp + p_clock_out) at time zone 'America/Lima';
  if v_end<=v_start or v_end-v_start>interval '18 hours' then raise exception 'invalid_hourly_shift'; end if;
  if p_attendance_id is null then
    insert into public.attendance(employee_id,clock_in,clock_out,source) values(p_employee_id,v_start,v_end,'admin_manual') returning * into v_row;
    insert into public.audit_logs(actor_id,action,entity_type,entity_id,after_data)
      values(p_actor,'attendance.created','attendance',v_row.id::text,jsonb_build_object('employee_id',p_employee_id,'work_date',p_work_date,'shift',p_shift,'clock_in',v_start,'clock_out',v_end,'source','admin_manual'));
  else
    select * into v_before from public.attendance where id=p_attendance_id for update;
    if not found or v_before.employee_id<>p_employee_id then raise exception 'attendance_not_found'; end if;
    update public.attendance set clock_in=v_start,clock_out=v_end,source='admin_correction',updated_at=now()
      where id=p_attendance_id returning * into v_row;
    insert into public.audit_logs(actor_id,action,entity_type,entity_id,before_data,after_data)
      values(p_actor,'attendance.corrected','attendance',v_row.id::text,to_jsonb(v_before),to_jsonb(v_row));
  end if;
  return v_row;
end; $$;

revoke all on function public.admin_payroll_save_employee(uuid,uuid,text,text,text,date,boolean,text,text,numeric,boolean,integer[]) from public,anon,authenticated;
revoke all on function public.admin_payroll_save_weekly_schedule(uuid,date,jsonb) from public,anon,authenticated;
revoke all on function public.admin_payroll_set_day(uuid,uuid,date,text,text,text) from public,anon,authenticated;
revoke all on function public.admin_payroll_save_mesero_shift(uuid,uuid,uuid,date,text,time,time) from public,anon,authenticated;
grant execute on function public.admin_payroll_save_employee(uuid,uuid,text,text,text,date,boolean,text,text,numeric,boolean,integer[]) to service_role;
grant execute on function public.admin_payroll_save_weekly_schedule(uuid,date,jsonb) to service_role;
grant execute on function public.admin_payroll_set_day(uuid,uuid,date,text,text,text) to service_role;
grant execute on function public.admin_payroll_save_mesero_shift(uuid,uuid,uuid,date,text,time,time) to service_role;
