begin;
-- Controlled compensation history deletion; preserve closed payroll, audit and revision.
create or replace function public.admin_personnel_write(p_actor uuid,p_action text,p_data jsonb,p_revision bigint default null) returns jsonb
language plpgsql security definer set search_path='' as $$
declare v_id uuid; v_date date; v_end date; v_before jsonb; v_row jsonb; v_employee public.employees;
  v_rule public.payroll_compensation_rules; v_record public.payroll_shift_records;
begin
  perform public.assert_active_admin(p_actor);
  -- All module writes and closes share this transaction lock. Revision protects
  -- the server-calculated snapshot against concurrent attendance/rule edits.
  perform pg_advisory_xact_lock(482001);
  if p_revision is not null and p_revision<>(select revision from public.payroll_revision where id) then raise exception 'stale_revision'; end if;
  v_date:=coalesce((p_data->>'work_date')::date,(p_data->>'effective_from')::date,(p_data->>'period_start')::date);
  if p_action in ('rule','schedule','record','concept','employee') and exists(select 1 from public.payroll_runs where status='closed' and
    (case when p_action='employee' then true when p_action in ('rule','schedule') then period_end>=v_date else v_date between period_start and period_end end)) then
    -- Employee identity/status remains editable; salary/history edits are blocked.
    if p_action<>'employee' then raise exception 'closed_period'; end if;
  end if;
  if p_action='employee' then
    v_id:=coalesce(nullif(p_data->>'id','')::uuid,gen_random_uuid());
    select to_jsonb(e) into v_before from public.employees e where id=v_id;
    if length(trim(coalesce(p_data->>'full_name','')))<2 or p_data->>'employment_type' not in ('fixed','occasional') then raise exception 'invalid_employee'; end if;
    if (p_data->>'ceased_on')::date<(p_data->>'hired_on')::date then raise exception 'invalid_dates'; end if;
    if exists(select 1 from public.payroll_runs where status='closed') and v_before is not null and
      ((v_before->>'hired_on') is distinct from (p_data->>'hired_on') or coalesce(v_before->>'ceased_on','') is distinct from coalesce(p_data->>'ceased_on','')) then raise exception 'closed_employee_dates'; end if;
    insert into public.employees(id,full_name,role,employment_type,hired_on,ceased_on,active,dni,notes)
      values(v_id,trim(p_data->>'full_name'),p_data->>'role',p_data->>'employment_type',(p_data->>'hired_on')::date,
        nullif(p_data->>'ceased_on','')::date,(p_data->>'active')::boolean,nullif(p_data->>'dni',''),coalesce(p_data->>'notes',''))
      on conflict(id) do update set full_name=excluded.full_name,role=excluded.role,employment_type=excluded.employment_type,
        hired_on=excluded.hired_on,ceased_on=excluded.ceased_on,active=excluded.active,dni=excluded.dni,notes=excluded.notes;
    v_row:=jsonb_build_object('id',v_id);
  elsif p_action='rule' then
    select * into v_rule from jsonb_populate_record(null::public.payroll_compensation_rules,p_data);
    select to_jsonb(r) into v_before from public.payroll_compensation_rules r where employee_id=v_rule.employee_id and effective_from=v_rule.effective_from;
    insert into public.payroll_compensation_rules(employee_id,effective_from,mode,hourly_rate,morning_rate,night_rate,daily_rate,monthly_salary,daily_morning,monthly_morning,ordinary_daily,ordinary_weekly,ot_first,ot_next)
      values(v_rule.employee_id,v_rule.effective_from,v_rule.mode,v_rule.hourly_rate,v_rule.morning_rate,v_rule.night_rate,v_rule.daily_rate,v_rule.monthly_salary,v_rule.daily_morning,v_rule.monthly_morning,v_rule.ordinary_daily,v_rule.ordinary_weekly,v_rule.ot_first,v_rule.ot_next)
      on conflict(employee_id,effective_from) do update set mode=excluded.mode,hourly_rate=excluded.hourly_rate,morning_rate=excluded.morning_rate,night_rate=excluded.night_rate,
        daily_rate=excluded.daily_rate,monthly_salary=excluded.monthly_salary,daily_morning=excluded.daily_morning,monthly_morning=excluded.monthly_morning,
        ordinary_daily=excluded.ordinary_daily,ordinary_weekly=excluded.ordinary_weekly,ot_first=excluded.ot_first,ot_next=excluded.ot_next
      returning to_jsonb(payroll_compensation_rules.*) into v_row;
  elsif p_action='delete_rule' then
    select * into v_rule from public.payroll_compensation_rules where id=(p_data->>'id')::uuid for update;
    if not found then raise exception 'rule_not_found'; end if;
    v_date:=v_rule.effective_from;
    if exists(select 1 from public.payroll_runs where status='closed' and period_end>=v_date) then raise exception 'closed_period'; end if;
    if (select count(*) from public.payroll_compensation_rules where employee_id=v_rule.employee_id)<=1 then raise exception 'last_compensation_rule'; end if;
    v_before:=to_jsonb(v_rule);
    delete from public.payroll_compensation_rules where id=v_rule.id returning to_jsonb(payroll_compensation_rules.*) into v_row;
  elsif p_action='schedule' then
    select to_jsonb(s) into v_before from public.payroll_schedules s where employee_id is not distinct from nullif(p_data->>'employee_id','')::uuid
      and effective_from=(p_data->>'effective_from')::date and weekday is not distinct from (p_data->>'weekday')::smallint and work_date is not distinct from (p_data->>'work_date')::date;
    insert into public.payroll_schedules(employee_id,effective_from,effective_to,weekday,work_date,morning,night,paid_rest,reason,morning_in,morning_out,night_in,night_out)
      values(nullif(p_data->>'employee_id','')::uuid,(p_data->>'effective_from')::date,nullif(p_data->>'effective_to','')::date,
        (p_data->>'weekday')::smallint,(p_data->>'work_date')::date,(p_data->>'morning')::boolean,(p_data->>'night')::boolean,
        (p_data->>'paid_rest')::boolean,coalesce(p_data->>'reason',''),(p_data->>'morning_in')::time,(p_data->>'morning_out')::time,(p_data->>'night_in')::time,(p_data->>'night_out')::time)
      on conflict(coalesce(employee_id,'00000000-0000-0000-0000-000000000000'::uuid),effective_from,coalesce(weekday,-1),coalesce(work_date,'0001-01-01'::date)) do update
        set effective_to=excluded.effective_to,morning=excluded.morning,night=excluded.night,paid_rest=excluded.paid_rest,reason=excluded.reason,
          morning_in=excluded.morning_in,morning_out=excluded.morning_out,night_in=excluded.night_in,night_out=excluded.night_out
      returning to_jsonb(payroll_schedules.*) into v_row;
  elsif p_action='record' then
    select * into v_record from jsonb_populate_record(null::public.payroll_shift_records,p_data);
    select * into v_employee from public.employees where id=v_record.employee_id;
    if not found or v_record.work_date<v_employee.hired_on or v_record.work_date>coalesce(v_employee.ceased_on,'9999-12-31') then raise exception 'invalid_attendance_date'; end if;
    select * into v_rule from public.payroll_compensation_rules where employee_id=v_record.employee_id and effective_from<=v_record.work_date order by effective_from desc limit 1;
    if not found then raise exception 'missing_rule'; end if;
    if v_rule.mode='hourly' and v_record.status='attended' and (v_record.clock_in is null or v_record.clock_out is null) then raise exception 'incomplete_hours'; end if;
    if v_record.clock_in is not null and v_record.pause_minutes>=extract(epoch from(case when v_record.clock_out>v_record.clock_in then v_record.clock_out-v_record.clock_in else v_record.clock_out-v_record.clock_in+interval '24 hours' end))/60 then raise exception 'invalid_pause'; end if;
    select to_jsonb(a) into v_before from public.payroll_shift_records a where employee_id=v_record.employee_id and work_date=v_record.work_date and shift=v_record.shift;
    insert into public.payroll_shift_records(employee_id,work_date,shift,status,clock_in,clock_out,pause_minutes,note,ot_approved,updated_by)
      values(v_record.employee_id,v_record.work_date,v_record.shift,v_record.status,v_record.clock_in,v_record.clock_out,v_record.pause_minutes,v_record.note,v_record.ot_approved,p_actor)
      on conflict(employee_id,work_date,shift) do update set status=excluded.status,clock_in=excluded.clock_in,clock_out=excluded.clock_out,
        pause_minutes=excluded.pause_minutes,note=excluded.note,ot_approved=excluded.ot_approved,updated_by=p_actor,updated_at=now()
      returning to_jsonb(payroll_shift_records.*) into v_row;
  elsif p_action='concept' then
    insert into public.payroll_concepts(employee_id,work_date,kind,amount,note,created_by)
      values((p_data->>'employee_id')::uuid,v_date,p_data->>'kind',(p_data->>'amount')::numeric,p_data->>'note',p_actor)
      returning to_jsonb(payroll_concepts.*) into v_row;
  elsif p_action='payment' then
    insert into public.payroll_cash_movements(request_id,employee_id,period_start,period_end,occurred_on,kind,method,amount,operation,note,created_by)
      values((p_data->>'request_id')::uuid,(p_data->>'employee_id')::uuid,v_date,(p_data->>'period_end')::date,(p_data->>'occurred_on')::date,
        p_data->>'kind',p_data->>'method',(p_data->>'amount')::numeric,coalesce(p_data->>'operation',''),coalesce(p_data->>'note',''),p_actor)
      on conflict(request_id) do nothing returning to_jsonb(payroll_cash_movements.*) into v_row;
  elsif p_action='reverse' then
    if length(trim(coalesce(p_data->>'reason','')))<3 then raise exception 'reason_required'; end if;
    update public.payroll_cash_movements set reversed_by=p_actor,reversed_at=now(),reversal_reason=p_data->>'reason'
      where id=(p_data->>'id')::uuid and reversed_at is null returning to_jsonb(payroll_cash_movements.*) into v_row;
    if v_row is null then raise exception 'payment_already_reversed'; end if;
  elsif p_action='run' then
    v_end:=(p_data->>'period_end')::date;
    if exists(select 1 from public.payroll_runs where status='closed' and period_start<=v_end and period_end>=v_date) then raise exception 'closed_period'; end if;
    if p_data->>'status' not in ('draft','review','closed') then raise exception 'invalid_status'; end if;
    insert into public.payroll_runs(period_start,period_end,status,snapshot,closed_by,closed_at)
      values(v_date,v_end,p_data->>'status',p_data->'snapshot',case when p_data->>'status'='closed' then p_actor end,case when p_data->>'status'='closed' then now() end)
      on conflict(period_start) do update set status=excluded.status,snapshot=excluded.snapshot,closed_by=excluded.closed_by,closed_at=excluded.closed_at
      returning to_jsonb(payroll_runs.*) into v_row;
  else raise exception 'invalid_action'; end if;
  update public.payroll_revision set revision=revision+1 where id;
  insert into public.audit_logs(actor_id,action,entity_type,entity_id,before_data,after_data)
    values(p_actor,'personnel.'||p_action,'personnel',coalesce(v_row->>'id','module'),v_before,v_row);
  return coalesce(v_row,'{}');
end $$;
commit;
