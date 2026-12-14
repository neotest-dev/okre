-- Audited deletion of attendance punches. Run manually after reviewing.
create or replace function public.admin_delete_attendance(
  p_actor uuid,
  p_attendance_id uuid,
  p_reason text
) returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_before public.attendance;
begin
  perform public.assert_active_admin(p_actor);

  if length(trim(coalesce(p_reason, ''))) < 3 or length(p_reason) > 1000 then
    raise exception 'deletion_reason_required';
  end if;

  select * into v_before
    from public.attendance
    where id = p_attendance_id
    for update;
  if not found then raise exception 'attendance_not_found'; end if;

  insert into public.audit_logs(actor_id, action, entity_type, entity_id, reason, before_data, after_data)
    values (
      p_actor,
      'attendance.deleted',
      'attendance',
      p_attendance_id::text,
      trim(p_reason),
      to_jsonb(v_before),
      jsonb_build_object('deleted', true)
    );

  delete from public.attendance where id = p_attendance_id;
  return jsonb_build_object('ok', true, 'attendance_id', p_attendance_id);
end;
$$;

revoke all on function public.admin_delete_attendance(uuid,uuid,text) from public, anon, authenticated;
grant execute on function public.admin_delete_attendance(uuid,uuid,text) to service_role;
