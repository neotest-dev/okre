-- Add a distinct daily rate for employees paid once per worked day.
alter table public.employees
  add column if not exists daily_rate numeric(12,2) not null default 0
    check (daily_rate >= 0);

alter table public.employees drop constraint if exists employees_pay_mode_check;
alter table public.employees add constraint employees_pay_mode_check
  check (pay_mode in ('turn','daily','fixed','hourly'));

drop function if exists public.admin_payroll_save_employee(uuid,uuid,text,text,text,date,boolean,text,text,numeric,boolean,integer[]);
create function public.admin_payroll_save_employee(
  p_actor uuid,p_employee_id uuid,p_full_name text,p_role text,p_employment_type text,
  p_hired_on date,p_active boolean,p_work_shift text,p_pay_mode text,p_monthly_salary numeric,
  p_daily_rate numeric,p_mesero_weekly_goal boolean,p_day_off_weekdays integer[]
) returns public.employees language plpgsql security definer set search_path = '' as $$
declare v_employee public.employees; v_before public.employees;
begin
  perform public.assert_active_admin(p_actor);
  if length(trim(coalesce(p_full_name,''))) not between 2 and 120 or p_hired_on is null
    or p_role not in ('Cocinero','Ayudante de cocina','Cajero','Mesero','Otros')
    or p_employment_type not in ('fixed','occasional')
    or p_work_shift not in ('morning','night','both')
    or p_pay_mode not in ('turn','daily','fixed','hourly')
    or p_monthly_salary < 0 or p_daily_rate < 0 or (p_pay_mode='daily' and p_daily_rate<=0)
    or (p_role='Cocinero' and (p_employment_type<>'fixed' or p_pay_mode<>'fixed'))
    or ((p_role='Mesero' or (p_role='Ayudante de cocina' and p_employment_type='occasional')) and p_pay_mode<>'hourly')
    or (p_role not in ('Cocinero','Mesero') and not (p_role='Ayudante de cocina' and p_employment_type='occasional')
      and p_pay_mode not in ('turn','daily','fixed'))
    or exists (select 1 from unnest(coalesce(p_day_off_weekdays,'{}')) as days(day) where day<0 or day>6) then
    raise exception 'invalid_payroll_employee';
  end if;
  if p_employee_id is null then
    insert into public.employees(full_name,role,employment_type,hired_on,active,work_shift,pay_mode,monthly_salary,daily_rate,mesero_weekly_goal,day_off_weekdays)
      values(trim(p_full_name),p_role,p_employment_type,p_hired_on,coalesce(p_active,true),p_work_shift,p_pay_mode,p_monthly_salary,
        p_daily_rate,coalesce(p_mesero_weekly_goal,true),coalesce(p_day_off_weekdays,'{}')) returning * into v_employee;
    insert into public.audit_logs(actor_id,action,entity_type,entity_id,after_data)
      values(p_actor,'payroll.employee_created','employee',v_employee.id::text,to_jsonb(v_employee));
  else
    select * into v_before from public.employees where id=p_employee_id for update;
    if not found then raise exception 'employee_not_found'; end if;
    update public.employees set full_name=trim(p_full_name),role=p_role,employment_type=p_employment_type,hired_on=p_hired_on,
      active=coalesce(p_active,true),work_shift=p_work_shift,pay_mode=p_pay_mode,monthly_salary=p_monthly_salary,daily_rate=p_daily_rate,
      mesero_weekly_goal=coalesce(p_mesero_weekly_goal,true),day_off_weekdays=coalesce(p_day_off_weekdays,'{}'),updated_at=now()
      where id=p_employee_id returning * into v_employee;
    insert into public.audit_logs(actor_id,action,entity_type,entity_id,before_data,after_data)
      values(p_actor,'payroll.employee_updated','employee',v_employee.id::text,to_jsonb(v_before),to_jsonb(v_employee));
  end if;
  return v_employee;
end; $$;

revoke all on function public.admin_payroll_save_employee(uuid,uuid,text,text,text,date,boolean,text,text,numeric,numeric,boolean,integer[]) from public,anon,authenticated;
grant execute on function public.admin_payroll_save_employee(uuid,uuid,text,text,text,date,boolean,text,text,numeric,numeric,boolean,integer[]) to service_role;
