-- Central editable cargo catalog. Existing employee.role text is retained so
-- attendance and payment history stays intact when a role is renamed.
begin;

create table if not exists public.employee_roles (
  id uuid primary key default gen_random_uuid(),
  name text not null check (length(trim(name)) between 2 and 80),
  active boolean not null default true,
  created_by uuid references public.admin_users(user_id),
  updated_by uuid references public.admin_users(user_id),
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);
create unique index if not exists employee_roles_name_ci_idx
  on public.employee_roles(lower(trim(name)));
alter table public.employee_roles enable row level security;
revoke all on public.employee_roles from anon, authenticated;
grant all on public.employee_roles to service_role;

insert into public.employee_roles(name)
select distinct trim(role) from public.employees where length(trim(role)) between 2 and 80
on conflict do nothing;
insert into public.employee_roles(name)
values ('Cocinero'),('Ayudante de cocina'),('Mesero'),('Cajero'),('Otros'),
       ('Mesero ocasional'),('Ayudante ocasional')
on conflict do nothing;

create or replace function public.admin_list_employee_roles(p_actor uuid)
returns jsonb language plpgsql security definer set search_path = '' as $$
begin
  perform public.assert_active_admin(p_actor);
  return coalesce((
    select jsonb_agg(jsonb_build_object(
      'id', r.id, 'name', r.name, 'active', r.active,
      'employee_count', (select count(*) from public.employees e where lower(trim(e.role))=lower(trim(r.name)))
    ) order by r.active desc, r.name)
    from public.employee_roles r
  ), '[]'::jsonb);
end;
$$;

create or replace function public.admin_manage_employee_role(
  p_actor uuid, p_action text, p_role_id uuid default null,
  p_name text default null, p_active boolean default null
) returns jsonb language plpgsql security definer set search_path = '' as $$
declare
  v_role public.employee_roles;
  v_before jsonb;
  v_name text:=trim(coalesce(p_name,''));
  v_changed bigint:=0;
begin
  perform public.assert_active_admin(p_actor);

  if p_action='create' then
    if length(v_name)<2 or length(v_name)>80 then raise exception 'invalid_employee_role_name'; end if;
    insert into public.employee_roles(name,created_by,updated_by)
      values(v_name,p_actor,p_actor) returning * into v_role;
    v_changed:=0;
  elsif p_action='rename' then
    if p_role_id is null or length(v_name)<2 or length(v_name)>80 then raise exception 'invalid_employee_role_name'; end if;
    select * into v_role from public.employee_roles where id=p_role_id for update;
    if not found then raise exception 'employee_role_not_found'; end if;
    v_before:=to_jsonb(v_role);
    if lower(trim(v_role.name))<>lower(v_name) then
      update public.employee_roles set name=v_name,updated_by=p_actor,updated_at=now()
        where id=p_role_id returning * into v_role;
      update public.employees set role=v_role.name,updated_at=now()
        where lower(trim(role))=lower(trim(v_before->>'name'));
      get diagnostics v_changed=row_count;
    else
      update public.employee_roles set name=v_name,updated_by=p_actor,updated_at=now()
        where id=p_role_id returning * into v_role;
    end if;
  elsif p_action='active' then
    if p_role_id is null or p_active is null then raise exception 'invalid_employee_role_state'; end if;
    select * into v_role from public.employee_roles where id=p_role_id for update;
    if not found then raise exception 'employee_role_not_found'; end if;
    v_before:=to_jsonb(v_role);
    if not p_active and exists(select 1 from public.employees e where lower(trim(e.role))=lower(trim(v_role.name))) then
      raise exception 'employee_role_in_use';
    end if;
    update public.employee_roles set active=p_active,updated_by=p_actor,updated_at=now()
      where id=p_role_id returning * into v_role;
  else
    raise exception 'invalid_employee_role_action';
  end if;

  insert into public.audit_logs(actor_id,action,entity_type,entity_id,before_data,after_data)
    values(p_actor,'employee_role.'||p_action,'employee_role',v_role.id::text,v_before,
      jsonb_build_object('id',v_role.id,'name',v_role.name,'active',v_role.active,'employees_updated',v_changed));
  return jsonb_build_object('id',v_role.id,'name',v_role.name,'active',v_role.active,'employees_updated',v_changed);
end;
$$;

revoke all on function public.admin_list_employee_roles(uuid) from public,anon,authenticated;
revoke all on function public.admin_manage_employee_role(uuid,text,uuid,text,boolean) from public,anon,authenticated;
grant execute on function public.admin_list_employee_roles(uuid) to service_role;
grant execute on function public.admin_manage_employee_role(uuid,text,uuid,text,boolean) to service_role;
commit;
