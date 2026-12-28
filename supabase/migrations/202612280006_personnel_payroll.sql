begin;
alter table public.employees add column if not exists dni text,
  add column if not exists ceased_on date,
  add column if not exists notes text not null default '';

create table public.payroll_compensation_rules (
  id uuid primary key default gen_random_uuid(), employee_id uuid not null references public.employees(id),
  effective_from date not null, mode text not null check(mode in ('hourly','turn','daily','monthly')),
  hourly_rate numeric(12,4) not null default 6.25 check(hourly_rate>=0),
  morning_rate numeric(12,2) not null default 50 check(morning_rate>=0),
  night_rate numeric(12,2) not null default 50 check(night_rate>=0),
  daily_rate numeric(12,2) not null default 80 check(daily_rate>=0),
  monthly_salary numeric(12,2) not null default 0 check(monthly_salary>=0),
  daily_morning numeric(6,3) not null default 57.5 check(daily_morning between 0 and 100),
  monthly_morning numeric(6,3) not null default 57 check(monthly_morning between 0 and 100),
  ordinary_daily numeric(5,2) check(ordinary_daily>0 and ordinary_daily<=24),
  ordinary_weekly numeric(6,2) check(ordinary_weekly>0 and ordinary_weekly<=168),
  ot_first numeric(6,2) not null default 25 check(ot_first>=0),
  ot_next numeric(6,2) not null default 35 check(ot_next>=0),
  created_at timestamptz not null default now(), unique(employee_id,effective_from)
);
create table public.payroll_schedules (
  id uuid primary key default gen_random_uuid(), employee_id uuid references public.employees(id),
  effective_from date not null, effective_to date, weekday smallint check(weekday between 0 and 6), work_date date,
  morning boolean not null, night boolean not null, paid_rest boolean not null default false,
  morning_in time not null default '08:00',morning_out time not null default '16:00',
  night_in time not null default '18:00',night_out time not null default '00:00',
  reason text not null default '',created_at timestamptz not null default now(),
  check((weekday is null)<>(work_date is null)),check(effective_to is null or effective_to>=effective_from)
);
create unique index payroll_schedules_version on public.payroll_schedules(coalesce(employee_id,'00000000-0000-0000-0000-000000000000'::uuid),effective_from,coalesce(weekday,-1),coalesce(work_date,'0001-01-01'::date));
create index payroll_schedules_employee_date on public.payroll_schedules(employee_id,effective_from);
create table public.payroll_shift_records (
  id uuid primary key default gen_random_uuid(), employee_id uuid not null references public.employees(id),
  work_date date not null, shift text not null check(shift in ('morning','night')),
  status text not null check(status in ('pending','attended','absence','paid_leave','unpaid_leave','rest','holiday','unscheduled')),
  clock_in time,clock_out time,pause_minutes integer not null default 0 check(pause_minutes>=0 and pause_minutes<1440),
  note text not null default '',ot_approved boolean not null default false,
  updated_by uuid not null references public.admin_users(user_id),updated_at timestamptz not null default now(),
  unique(employee_id,work_date,shift),check((clock_in is null)=(clock_out is null)),check(clock_in is null or clock_in<>clock_out)
);
create index payroll_records_date on public.payroll_shift_records(work_date,employee_id);
create table public.payroll_concepts (
  id uuid primary key default gen_random_uuid(),employee_id uuid not null references public.employees(id),
  work_date date not null,kind text not null check(kind in ('addition','deduction','manual_overtime')),
  amount numeric(12,2) not null check(amount>0),note text not null check(length(trim(note))>0),
  created_by uuid not null references public.admin_users(user_id),created_at timestamptz not null default now()
);
create table public.payroll_runs (
  id uuid primary key default gen_random_uuid(),period_start date not null unique,period_end date not null,
  status text not null check(status in ('draft','review','closed')),snapshot jsonb,
  closed_by uuid references public.admin_users(user_id),closed_at timestamptz,
  check(period_end>=period_start),check(status<>'closed' or snapshot is not null)
);
create table public.payroll_cash_movements (
  id uuid primary key default gen_random_uuid(),request_id uuid not null unique,
  employee_id uuid not null references public.employees(id),period_start date not null,period_end date not null,
  occurred_on date not null,kind text not null check(kind in ('advance','partial','settlement')),
  method text not null check(method in ('cash','yape','transfer')),amount numeric(12,2) not null check(amount>0),
  operation text not null default '',note text not null default '',
  created_by uuid not null references public.admin_users(user_id),created_at timestamptz not null default now(),
  reversed_by uuid references public.admin_users(user_id),reversed_at timestamptz,reversal_reason text,
  check(period_end>=period_start)
);
create index payroll_movements_period on public.payroll_cash_movements(period_start,employee_id);
create table public.payroll_revision (id boolean primary key default true check(id),revision bigint not null default 0);
insert into public.payroll_revision values(true,0);

create function public.payroll_protect_closed_run() returns trigger language plpgsql set search_path='' as $$
begin
  if old.status='closed' then raise exception 'closed_period_immutable'; end if;
  if tg_op='DELETE' then return old; end if;
  return new;
end $$;
create trigger payroll_runs_immutable before update or delete on public.payroll_runs
for each row execute function public.payroll_protect_closed_run();

-- Initial versions explicitly preserve existing profiles. No matching by employee name.
insert into public.payroll_compensation_rules(employee_id,effective_from,mode,hourly_rate,morning_rate,night_rate,daily_rate,monthly_salary)
select id,hired_on,case when role='Mesero' then 'hourly' when role='Ayudante de cocina' then case when pay_mode='daily' then 'daily' else 'turn' end when pay_mode='fixed' then 'monthly' when pay_mode='hourly' then 'hourly' else 'turn' end,
6.25,50,50,case when daily_rate>0 then daily_rate else 80 end,monthly_salary from public.employees;
insert into public.payroll_schedules(employee_id,effective_from,weekday,morning,night)
select null,'2000-01-01',d,d<>6,d<>5 from generate_series(0,6) as d;
insert into public.payroll_schedules(employee_id,effective_from,weekday,morning,night)
select null,effective_from,weekday,morning_open,night_open from public.payroll_weekly_schedule
on conflict(coalesce(employee_id,'00000000-0000-0000-0000-000000000000'::uuid),effective_from,coalesce(weekday,-1),coalesce(work_date,'0001-01-01'::date)) do nothing;
insert into public.payroll_schedules(employee_id,effective_from,work_date,morning,night,reason)
select null,holiday_date,holiday_date,
  not bool_or(shift in ('all','morning')),not bool_or(shift in ('all','night')),string_agg(name,' / ')
from public.payroll_holidays group by holiday_date;
insert into public.payroll_schedules(employee_id,effective_from,weekday,morning,night,paid_rest)
select e.id,e.hired_on,d,
 e.work_shift in ('morning','both') and not(d=any(e.day_off_weekdays)),
 e.work_shift in ('night','both') and not(d=any(e.day_off_weekdays)),d=any(e.day_off_weekdays)
from public.employees e cross join generate_series(0,6) as d where e.employment_type='fixed';

do $$ declare t text; begin
  foreach t in array array['payroll_compensation_rules','payroll_schedules','payroll_shift_records','payroll_concepts','payroll_runs','payroll_cash_movements','payroll_revision'] loop
    execute format('alter table public.%I enable row level security',t);
    execute format('revoke all on public.%I from anon,authenticated',t);
    execute format('grant all on public.%I to service_role',t);
  end loop;
end $$;

create function public.admin_personnel_data(p_actor uuid) returns jsonb
language plpgsql security definer set search_path='' as $$
begin
  perform public.assert_active_admin(p_actor);
  return jsonb_build_object(
    'revision',(select revision from public.payroll_revision where id),
    'employees',(select coalesce(jsonb_agg(to_jsonb(e) order by full_name),'[]') from public.employees e),
    'rules',(select coalesce(jsonb_agg(to_jsonb(r)),'[]') from public.payroll_compensation_rules r),
    'schedules',(select coalesce(jsonb_agg(to_jsonb(s)),'[]') from public.payroll_schedules s),
    'records',(select coalesce(jsonb_agg(to_jsonb(a)),'[]') from public.payroll_shift_records a),
    'concepts',(select coalesce(jsonb_agg(to_jsonb(c)),'[]') from public.payroll_concepts c),
    'runs',(select coalesce(jsonb_agg(to_jsonb(r) order by period_start desc),'[]') from public.payroll_runs r),
    'legacyRuns',(select coalesce(jsonb_agg(to_jsonb(r) order by period_start desc),'[]') from public.payroll_period_closures r),
    'legacyTransactions',(select coalesce(jsonb_agg(to_jsonb(r) order by occurred_on desc),'[]') from public.payroll_transactions r),
    'payments',(select coalesce(jsonb_agg(to_jsonb(p) order by created_at desc),'[]') from public.payroll_cash_movements p));
end $$;

create function public.admin_personnel_write(p_actor uuid,p_action text,p_data jsonb,p_revision bigint default null) returns jsonb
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
revoke all on function public.admin_personnel_data(uuid) from public,anon,authenticated;
revoke all on function public.admin_personnel_write(uuid,text,jsonb,bigint) from public,anon,authenticated;
grant execute on function public.admin_personnel_data(uuid) to service_role;
grant execute on function public.admin_personnel_write(uuid,text,jsonb,bigint) to service_role;
commit;
