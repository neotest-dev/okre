-- Versioned QR menus. Run after 202612090001_attendance_mvp.sql.
create table if not exists public.menu_versions (
  id uuid primary key default gen_random_uuid(),
  title text not null check (length(trim(title)) between 2 and 120),
  menu_data jsonb not null check (jsonb_typeof(menu_data) = 'array'),
  is_active boolean not null default false,
  created_by uuid not null references public.admin_users(user_id),
  updated_by uuid not null references public.admin_users(user_id),
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);

create unique index if not exists menu_versions_one_active_idx
  on public.menu_versions(is_active) where is_active;
create index if not exists menu_versions_updated_idx on public.menu_versions(updated_at desc);

alter table public.menu_versions enable row level security;
drop policy if exists menu_versions_public_active on public.menu_versions;
create policy menu_versions_public_active on public.menu_versions
  for select to anon, authenticated using (is_active);
drop policy if exists menu_versions_admin_all on public.menu_versions;
create policy menu_versions_admin_all on public.menu_versions
  for all to authenticated using ((select public.is_active_admin()))
  with check ((select public.is_active_admin()));

revoke all on public.menu_versions from anon, authenticated;
grant select on public.menu_versions to anon, authenticated;
grant all on public.menu_versions to service_role;

create or replace function public.admin_create_menu_version(
  p_actor uuid, p_title text, p_menu_data jsonb
) returns public.menu_versions
language plpgsql security definer set search_path = '' as $$
declare v_menu public.menu_versions;
begin
  perform public.assert_active_admin(p_actor);
  if length(trim(coalesce(p_title, ''))) < 2 then raise exception 'menu_title_required'; end if;
  if jsonb_typeof(p_menu_data) <> 'array' or jsonb_array_length(p_menu_data) = 0 then
    raise exception 'menu_data_must_be_nonempty_array';
  end if;
  insert into public.menu_versions(title, menu_data, created_by, updated_by)
    values (trim(p_title), p_menu_data, p_actor, p_actor) returning * into v_menu;
  insert into public.audit_logs(actor_id, action, entity_type, entity_id, after_data)
    values (p_actor, 'menu.created', 'menu', v_menu.id::text,
      jsonb_build_object('title', v_menu.title, 'category_count', jsonb_array_length(v_menu.menu_data)));
  return v_menu;
end;
$$;

create or replace function public.admin_save_menu_version(
  p_actor uuid, p_menu_id uuid, p_title text, p_menu_data jsonb
) returns public.menu_versions
language plpgsql security definer set search_path = '' as $$
declare v_before public.menu_versions; v_after public.menu_versions;
begin
  perform public.assert_active_admin(p_actor);
  select * into v_before from public.menu_versions where id = p_menu_id for update;
  if not found then raise exception 'menu_not_found'; end if;
  if v_before.is_active then raise exception 'active_menu_is_immutable'; end if;
  if length(trim(coalesce(p_title, ''))) < 2 then raise exception 'menu_title_required'; end if;
  if jsonb_typeof(p_menu_data) <> 'array' or jsonb_array_length(p_menu_data) = 0 then
    raise exception 'menu_data_must_be_nonempty_array';
  end if;
  update public.menu_versions set title = trim(p_title), menu_data = p_menu_data,
    updated_by = p_actor, updated_at = now() where id = p_menu_id returning * into v_after;
  insert into public.audit_logs(actor_id, action, entity_type, entity_id, before_data, after_data)
    values (p_actor, 'menu.updated', 'menu', p_menu_id::text,
      jsonb_build_object('title', v_before.title, 'menu_data', v_before.menu_data),
      jsonb_build_object('title', v_after.title, 'menu_data', v_after.menu_data));
  return v_after;
end;
$$;

create or replace function public.admin_publish_menu_version(
  p_actor uuid, p_menu_id uuid
) returns public.menu_versions
language plpgsql security definer set search_path = '' as $$
declare v_menu public.menu_versions; v_previous jsonb;
begin
  perform public.assert_active_admin(p_actor);
  select jsonb_build_object('id', id, 'title', title) into v_previous
    from public.menu_versions where is_active for update;
  select * into v_menu from public.menu_versions where id = p_menu_id for update;
  if not found then raise exception 'menu_not_found'; end if;
  update public.menu_versions set is_active = false, updated_at = now()
    where is_active and id <> p_menu_id;
  update public.menu_versions set is_active = true, updated_by = p_actor, updated_at = now()
    where id = p_menu_id returning * into v_menu;
  insert into public.audit_logs(actor_id, action, entity_type, entity_id, before_data, after_data)
    values (p_actor, 'menu.published', 'menu', p_menu_id::text, v_previous,
      jsonb_build_object('id', v_menu.id, 'title', v_menu.title));
  return v_menu;
end;
$$;

revoke all on function public.admin_create_menu_version(uuid,text,jsonb) from public, anon, authenticated;
revoke all on function public.admin_save_menu_version(uuid,uuid,text,jsonb) from public, anon, authenticated;
revoke all on function public.admin_publish_menu_version(uuid,uuid) from public, anon, authenticated;
grant execute on function public.admin_create_menu_version(uuid,text,jsonb) to service_role;
grant execute on function public.admin_save_menu_version(uuid,uuid,text,jsonb) to service_role;
grant execute on function public.admin_publish_menu_version(uuid,uuid) to service_role;
