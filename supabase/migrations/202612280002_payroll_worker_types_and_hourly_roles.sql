-- Distinguish fixed/occasional workers and apply the payroll rules by role.
alter table public.employees
  add column if not exists employment_type text not null default 'fixed';

alter table public.employees
  drop constraint if exists employees_employment_type_check;
alter table public.employees
  add constraint employees_employment_type_check
  check (employment_type in ('fixed', 'occasional'));

-- Cooks use the fixed monthly salary rule; meseros and occasional kitchen
-- assistants are hourly; fixed kitchen assistants and cashiers are paid/turn.
update public.employees
set employment_type = coalesce(employment_type, 'fixed'),
    pay_mode = case
      when role = 'Cocinero' then 'fixed'
      when role = 'Mesero' then 'hourly'
      when role = 'Ayudante de cocina' and employment_type = 'occasional' then 'hourly'
      else 'turn'
    end,
    monthly_salary = case when role = 'Cocinero' and monthly_salary = 0 then 3000 else monthly_salary end;

drop function if exists public.admin_payroll_save_employee(uuid,uuid,text,text,date,boolean,text,text,numeric,boolean,integer[]);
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
    or ((p_role = 'Cajero' or (p_role = 'Ayudante de cocina' and p_employment_type = 'fixed')) and p_pay_mode <> 'turn')
    or (p_role = 'Otros' and p_pay_mode = 'hourly')
    or exists (select 1 from unnest(coalesce(p_day_off_weekdays, '{}')) as days(day) where day < 0 or day > 6) then
    raise exception 'invalid_payroll_employee';
  end if;
  if p_employee_id is null then
    insert into public.employees(full_name, role, employment_type, hired_on, active, work_shift, pay_mode, monthly_salary,
      mesero_weekly_goal, day_off_weekdays)
    values (trim(p_full_name), p_role, p_employment_type, p_hired_on, coalesce(p_active,true), p_work_shift, p_pay_mode,
      p_monthly_salary, coalesce(p_mesero_weekly_goal,true), coalesce(p_day_off_weekdays,'{}'))
    returning * into v_employee;
    insert into public.audit_logs(actor_id, action, entity_type, entity_id, after_data)
      values (p_actor,'payroll.employee_created','employee',v_employee.id::text,to_jsonb(v_employee));
  else
    select * into v_before from public.employees where id=p_employee_id for update;
    if not found then raise exception 'employee_not_found'; end if;
    update public.employees set full_name=trim(p_full_name), role=p_role, employment_type=p_employment_type, hired_on=p_hired_on,
      active=coalesce(p_active,true), work_shift=p_work_shift, pay_mode=p_pay_mode,
      monthly_salary=p_monthly_salary, mesero_weekly_goal=coalesce(p_mesero_weekly_goal,true),
      day_off_weekdays=coalesce(p_day_off_weekdays,'{}'), updated_at=now()
      where id=p_employee_id returning * into v_employee;
    insert into public.audit_logs(actor_id, action, entity_type, entity_id, before_data, after_data)
      values (p_actor,'payroll.employee_updated','employee',v_employee.id::text,to_jsonb(v_before),to_jsonb(v_employee));
  end if;
  return v_employee;
end; $$;

revoke all on function public.admin_payroll_save_employee(uuid,uuid,text,text,text,date,boolean,text,text,numeric,boolean,integer[]) from public,anon,authenticated;
grant execute on function public.admin_payroll_save_employee(uuid,uuid,text,text,text,date,boolean,text,text,numeric,boolean,integer[]) to service_role;

create or replace function public.admin_payroll_save_mesero_shift(
  p_actor uuid,p_employee_id uuid,p_attendance_id uuid,p_work_date date,p_clock_in time,p_clock_out time
) returns public.attendance
language plpgsql security definer set search_path = '' as $$
declare v_row public.attendance; v_before public.attendance; v_start timestamptz; v_end timestamptz;
  v_employee public.employees;
begin
  perform public.assert_active_admin(p_actor);
  select * into v_employee from public.employees where id=p_employee_id;
  if not found or not (
    v_employee.role = 'Mesero'
    or (v_employee.role = 'Ayudante de cocina' and v_employee.employment_type = 'occasional')
  ) then raise exception 'hourly_worker_required'; end if;
  if p_work_date < v_employee.hired_on or p_clock_in is null or p_clock_out is null then raise exception 'invalid_hourly_shift'; end if;
  v_start := (p_work_date::timestamp + p_clock_in) at time zone 'America/Lima';
  v_end := ((p_work_date + case when p_clock_out <= p_clock_in then 1 else 0 end)::timestamp + p_clock_out) at time zone 'America/Lima';
  if v_end <= v_start or v_end - v_start > interval '18 hours' then raise exception 'invalid_hourly_shift'; end if;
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

revoke all on function public.admin_payroll_save_mesero_shift(uuid,uuid,uuid,date,time,time) from public,anon,authenticated;
grant execute on function public.admin_payroll_save_mesero_shift(uuid,uuid,uuid,date,time,time) to service_role;
