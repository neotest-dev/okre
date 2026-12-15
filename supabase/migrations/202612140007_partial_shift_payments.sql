-- Track the number of shifts paid per employee and report period.
-- Run manually after reviewing, following prior migrations.
alter table public.payment_status
  add column if not exists paid_shifts integer not null default 0;

do $$
begin
  if not exists (
    select 1 from pg_constraint
    where conrelid = 'public.payment_status'::regclass
      and conname = 'payment_status_paid_shifts_nonnegative'
  ) then
    alter table public.payment_status
      add constraint payment_status_paid_shifts_nonnegative check (paid_shifts >= 0);
  end if;
end;
$$;

do $$
declare
  v_constraint record;
begin
  for v_constraint in
    select conname
    from pg_constraint
    where conrelid = 'public.payment_status'::regclass
      and contype = 'c'
      and (pg_get_constraintdef(oid) like '%status%' or pg_get_constraintdef(oid) like '%paid_at%')
  loop
    execute format('alter table public.payment_status drop constraint %I', v_constraint.conname);
  end loop;
end;
$$;

alter table public.payment_status
  add constraint payment_status_status_check check (status in ('paid', 'partial', 'pending'));
alter table public.payment_status
  add constraint payment_status_paid_at_check check (
    (status = 'pending' and paid_at is null)
    or (status in ('paid', 'partial') and paid_at is not null)
  );

-- Older period-wide "paid" records represented all shifts in that period.
update public.payment_status p
set paid_shifts = (
  select count(*)::integer
  from public.attendance a
  where a.employee_id = p.employee_id
    and (a.clock_in at time zone 'America/Lima')::date between p.period_start and p.period_end
)
where p.status = 'paid' and p.paid_shifts = 0;

create or replace function public.admin_set_paid_shifts(
  p_actor uuid,
  p_employee_id uuid,
  p_period_start date,
  p_period_end date,
  p_paid_shifts integer,
  p_note text default null
) returns public.payment_status
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_total_shifts integer;
  v_status text;
  v_paid_at timestamptz;
  v_payment public.payment_status;
  v_before jsonb;
begin
  perform public.assert_active_admin(p_actor);
  if p_period_end < p_period_start or p_paid_shifts is null or p_paid_shifts < 0
    or length(coalesce(p_note, '')) > 1000 then
    raise exception 'invalid_payment_period';
  end if;

  select count(*)::integer into v_total_shifts
  from public.attendance a
  where a.employee_id = p_employee_id
    and (a.clock_in at time zone 'America/Lima')::date between p_period_start and p_period_end;
  if p_paid_shifts > v_total_shifts then
    raise exception 'paid_shift_count_exceeds_total';
  end if;

  v_status := case
    when v_total_shifts > 0 and p_paid_shifts = v_total_shifts then 'paid'
    when p_paid_shifts > 0 then 'partial'
    else 'pending'
  end;
  v_paid_at := case when p_paid_shifts > 0 then now() else null end;

  select to_jsonb(p) into v_before
  from public.payment_status p
  where p.employee_id = p_employee_id
    and p.period_start = p_period_start
    and p.period_end = p_period_end
  for update;

  insert into public.payment_status(
    employee_id, period_start, period_end, status, paid_at, paid_shifts, note, updated_by, updated_at
  ) values (
    p_employee_id, p_period_start, p_period_end, v_status, v_paid_at, p_paid_shifts,
    nullif(trim(p_note), ''), p_actor, now()
  )
  on conflict (employee_id, period_start, period_end) do update set
    status = excluded.status,
    paid_at = excluded.paid_at,
    paid_shifts = excluded.paid_shifts,
    note = excluded.note,
    updated_by = excluded.updated_by,
    updated_at = now()
  returning * into v_payment;

  insert into public.audit_logs(actor_id, action, entity_type, entity_id, before_data, after_data)
    values (
      p_actor,
      'payment.shift_count_changed',
      'payment',
      v_payment.id::text,
      v_before,
      jsonb_build_object(
        'employee_id', p_employee_id,
        'period_start', p_period_start,
        'period_end', p_period_end,
        'paid_shifts', p_paid_shifts,
        'total_shifts', v_total_shifts,
        'status', v_status,
        'paid_at', v_paid_at
      )
    );

  return v_payment;
end;
$$;

revoke all on function public.admin_set_paid_shifts(uuid,uuid,date,date,integer,text) from public, anon, authenticated;
grant execute on function public.admin_set_paid_shifts(uuid,uuid,date,date,integer,text) to service_role;
