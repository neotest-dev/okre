-- Audited deletion of employees without attendance/payment history.
-- Run manually after reviewing, following prior migrations.
create or replace function public.admin_delete_employee(
  p_actor uuid,
  p_employee_id uuid,
  p_reason text
) returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_before public.employees;
begin
  perform public.assert_active_admin(p_actor);

  if length(trim(coalesce(p_reason, ''))) < 3 or length(p_reason) > 1000 then
    raise exception 'deletion_reason_required';
  end if;

  select * into v_before
    from public.employees
    where id = p_employee_id
    for update;
  if not found then raise exception 'employee_not_found'; end if;

  if exists (select 1 from public.attendance where employee_id = p_employee_id) then
    raise exception 'employee_has_attendance';
  end if;
  if exists (select 1 from public.payment_status where employee_id = p_employee_id) then
    raise exception 'employee_has_payments';
  end if;

  insert into public.audit_logs(actor_id, action, entity_type, entity_id, reason, before_data, after_data)
    values (
      p_actor,
      'employee.deleted',
      'employee',
      p_employee_id::text,
      trim(p_reason),
      to_jsonb(v_before),
      jsonb_build_object('deleted', true)
    );

  delete from public.employees where id = p_employee_id;
  return jsonb_build_object('ok', true, 'employee_id', p_employee_id);
end;
$$;

revoke all on function public.admin_delete_employee(uuid,uuid,text) from public, anon, authenticated;
grant execute on function public.admin_delete_employee(uuid,uuid,text) to service_role;
