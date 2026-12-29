-- Add editable lunch-menu masthead settings to the MENU draft.
-- Run manually after the existing menu migrations.
update public.menu_versions
set menu_data = jsonb_set(
  menu_data,
  '{0,presentacion}',
  coalesce(menu_data -> 0 -> 'presentacion', '{}'::jsonb) || jsonb_build_object(
    'titulo', 'ALMUERZO',
    'fecha', 'Martes, 29 de diciembre',
    'nota', 'El menú Criollo y Ejecutivo incluye entrada y su vaso de refresco (cebada)'
  ),
  true
),
updated_at = now()
where title = 'MENU'
  and jsonb_typeof(menu_data) = 'array'
  and jsonb_array_length(menu_data) > 0
  and not (menu_data -> 0 ? 'presentacion');
