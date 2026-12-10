-- Audited deletion of menu drafts. Run after 202612090002_menu_versions.sql.
create or replace function public.admin_delete_menu_version(
  p_actor uuid, p_menu_id uuid
) returns jsonb
language plpgsql security definer set search_path = '' as $$
declare v_menu public.menu_versions;
begin
  perform public.assert_active_admin(p_actor);
  select * into v_menu from public.menu_versions where id = p_menu_id for update;
  if not found then raise exception 'menu_not_found'; end if;
  if v_menu.is_active then raise exception 'active_menu_cannot_be_deleted'; end if;
  delete from public.menu_versions where id = p_menu_id;
  insert into public.audit_logs(actor_id, action, entity_type, entity_id, before_data)
    values (p_actor, 'menu.draft_deleted', 'menu', p_menu_id::text,
      jsonb_build_object('title', v_menu.title, 'menu_data', v_menu.menu_data));
  return jsonb_build_object('id', v_menu.id, 'title', v_menu.title);
end;
$$;

revoke all on function public.admin_delete_menu_version(uuid,uuid) from public, anon, authenticated;
grant execute on function public.admin_delete_menu_version(uuid,uuid) to service_role;
