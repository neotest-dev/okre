-- Split the night-menu draft into the four page groupings from the supplied design.
-- Keeps category/item content and only updates its page number.
update public.menu_versions as m
set menu_data = (
  select jsonb_agg(
    jsonb_set(
      e.category,
      '{pagina}',
      to_jsonb(case lower(e.category ->> 'titulo')
        when 'alitas' then 1
        when 'carta' then 2
        when 'broaster' then 2
        when 'mollejitas' then 2
        when 'parrillas' then 3
        when 'bebidas' then 3
        when 'gaseosas' then 3
        when 'cafés' then 4
        when 'adicionales' then 4
        else coalesce((e.category ->> 'pagina')::integer, 4)
      end),
      true
    ) order by e.ordinality
  )
  from jsonb_array_elements(m.menu_data) with ordinality as e(category, ordinality)
)
where m.title = 'CARTA NOCHE'
  and m.is_active = false
  and m.menu_data -> 0 -> 'presentacion' ->> 'tipo' = 'alitas';
