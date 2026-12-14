-- Permit audited removal of devices while retaining attendance/audit history.
-- Run manually after reviewing, following prior migrations.
alter table public.attendance
  drop constraint if exists attendance_device_id_fkey;
alter table public.attendance
  add constraint attendance_device_id_fkey
  foreign key (device_id) references public.authorized_devices(id) on delete set null;

alter table public.audit_logs
  drop constraint if exists audit_logs_device_id_fkey;
alter table public.audit_logs
  add constraint audit_logs_device_id_fkey
  foreign key (device_id) references public.authorized_devices(id) on delete set null;

create or replace function public.admin_delete_device(
  p_actor uuid,
  p_device_id uuid,
  p_reason text
) returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_before public.authorized_devices;
begin
  perform public.assert_active_admin(p_actor);

  if length(trim(coalesce(p_reason, ''))) < 3 or length(p_reason) > 1000 then
    raise exception 'deletion_reason_required';
  end if;

  select * into v_before
    from public.authorized_devices
    where id = p_device_id
    for update;
  if not found then raise exception 'device_not_found'; end if;

  insert into public.audit_logs(actor_id, action, entity_type, entity_id, reason, before_data, after_data)
    values (
      p_actor,
      'device.deleted',
      'device',
      p_device_id::text,
      trim(p_reason),
      jsonb_build_object('label', v_before.label, 'created_at', v_before.created_at, 'revoked_at', v_before.revoked_at),
      jsonb_build_object('deleted', true)
    );

  delete from public.authorized_devices where id = p_device_id;
  return jsonb_build_object('ok', true, 'device_id', p_device_id, 'label', v_before.label);
end;
$$;

revoke all on function public.admin_delete_device(uuid,uuid,text) from public, anon, authenticated;
grant execute on function public.admin_delete_device(uuid,uuid,text) to service_role;
