-- Edit both values before running in Supabase SQL Editor.
-- Create this user first in Authentication > Users > Add user.
insert into public.admin_users (user_id, full_name, active)
select id, 'Nombre del administrador', true
from auth.users
where email = 'admin@example.com'
on conflict (user_id) do update
set full_name = excluded.full_name, active = true;

-- The statement should return one inserted/updated row. If it returns none,
-- verify the email exactly matches the user created in Supabase Auth.
