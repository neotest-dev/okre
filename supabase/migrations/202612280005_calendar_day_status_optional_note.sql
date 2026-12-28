-- Calendar-based day rests and absences without a required explanation.
alter table public.payroll_day_entries
  drop constraint if exists payroll_day_entries_check;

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
        from public.payroll_day_entries where employee_id=p_employee_id and work_date=p_work_date and shift='all'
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

revoke all on function public.admin_payroll_set_day(uuid,uuid,date,text,text,text) from public,anon,authenticated;
grant execute on function public.admin_payroll_set_day(uuid,uuid,date,text,text,text) to service_role;
